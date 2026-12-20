import Foundation

/// A one-time, restorable copy independent of CloudKit sync. Use the release
/// exporter, its activity lock, cancellation controls and Backup History.
@MainActor
enum EtoSetupBackup {
    static func start() {
        #if !FORK_NO_ICLOUD
        let controller = BackupRunController.shared
        let history = BackupHistory.shared
        let categories: Set<BackupCategory> = [.chats, .memory]
        let record = history.begin(backupId: "", categories: categories.map(\.rawValue).sorted(), encrypted: false)
        guard !controller.isRunning, BackupExportJournal.interrupted() == nil else {
            history.fail(record, message: AppLocalized("Finish the existing backup before starting a new one."))
            return
        }
        let task = Task { @MainActor in
            let token = controller.currentToken
            defer { controller.finished(token: token) }
            do {
                let options = BackupExporter.Options(categories: categories, includeCredentials: false)
                let result = try await BackupExporter().export(options: options, onBackupId: { id in
                    Task { @MainActor in history.setBackupId(record, id) }
                }, progress: { line in
                    Task { @MainActor in
                        if controller.runningRecordId == record { controller.update(status: line) }
                    }
                })
                let stable = try BackupDelivery.moveToVisibleStorage(result.packageURL)
                let identifier = ICloudSharedZoneTransport.containerIdentifier
                controller.update(status: AppLocalized("Saving to iCloud Drive…"))
                var failure: String?
                do {
                    try Task.checkCancellation()
                    try await Task.detached(priority: .utility) {
                        let fm = FileManager.default
                        guard let container = fm.url(forUbiquityContainerIdentifier: identifier) else {
                            throw CocoaError(.ubiquitousFileUnavailable)
                        }
                        let folder = container.appendingPathComponent("Documents/Backups", isDirectory: true)
                        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                        _ = try BackupDelivery.copyToMountedFolder(stable, into: folder)
                    }.value
                } catch {
                    failure = error.localizedDescription
                    history.log(record, AppLocalized("Kept a local copy. Check iCloud Drive and retry from Backup & Restore."), isProblem: true)
                }
                history.finish(record, totalBytes: result.totalBytes, skippedFiles: result.skippedFiles,
                               packageName: stable.lastPathComponent,
                               destinations: [.init(name: "iCloud Drive", succeeded: failure == nil, detail: failure)])
            } catch {
                history.fail(record, message: error.localizedDescription)
            }
        }
        if controller.started(task: task) { controller.attach(recordId: record) }
        #endif
    }
}
