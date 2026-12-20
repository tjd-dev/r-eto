import CloudKit
import SwiftUI
import UserNotifications

/// The toggles are a draft. Opening this screen never requests permission,
/// starts a backup or changes a running service.
@MainActor
final class EtoSetupOptions: ObservableObject {
    @Published var sync = true { didSet { review = false } }
    @Published var backup = true { didSet { review = false } }
    @Published var background = true { didSet { review = false } }
    @Published var notifications = true { didSet { review = false } }
    @Published var choices: [UploadPolicy.Category: Bool] = [:] { didSet { review = false } }
    @Published var review = false
    @Published private(set) var applying = false
    @Published private(set) var notificationDenied = false
    @Published private(set) var refreshStatus = UIApplication.shared.backgroundRefreshStatus
    @Published private(set) var issue: LocalizedStringKey?
    @Published private(set) var historyCount = 0
    private var loaded = false
    private var enabledSpeechDuringSetup = false
    @Published private(set) var cloudUnavailable = false
    private(set) var backupReady = false

    func prepare(revisiting: Bool) {
        guard !loaded, ProtectedDataGate.isAvailable else { return }
        loaded = true
        let enabled = SyncV2Bootstrap.isEnabled
        for category in UploadPolicy.Category.allCases { choices[category] = UploadPolicy.isEnabled(category) }
        if revisiting {
            let manager = BackgroundKeepAliveManager.shared
            sync = enabled
            backup = false // A second snapshot is always intentional.
            background = manager.enhancedBackgroundEnabled
            notifications = manager.backgroundNotificationsEnabled
        }
        #if FORK_NO_ICLOUD
        sync = false
        backup = false
        #endif
    }

    func refresh() async {
        refreshStatus = UIApplication.shared.backgroundRefreshStatus
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        if notificationDenied && status == .authorized && !applying { notifications = true }
        notificationDenied = status == .denied
    }

    // Return false when the user needs a chance to review a refusal or an
    // existing history upload. A failed service never blocks the other ones.
    func apply() async -> Bool {
        guard !applying else { return false }
        guard loaded, ProtectedDataGate.isAvailable else {
            issue = "Unlock your device and try again."
            return false
        }
        applying = true
        defer { applying = false }
        issue = nil
        backupReady = false
        cloudUnavailable = false
        historyCount = 0
        let manager = BackgroundKeepAliveManager.shared
        if manager.enhancedBackgroundEnabled != background {
            if background { enabledSpeechDuringSetup = !manager.backgroundSpeakEnabled }
            manager.enhancedBackgroundEnabled = background
            if !background && enabledSpeechDuringSetup {
                manager.backgroundSpeakEnabled = false
                enabledSpeechDuringSetup = false
            }
        }
        if #available(iOS 26, *) {
            if manager.continuedProcessingPreferred != background { manager.continuedProcessingPreferred = background }
        }
        let wantedNotifications = notifications
        var allowed = false
        if notifications {
            let center = UNUserNotificationCenter.current()
            let current = await center.notificationSettings().authorizationStatus
            if current == .notDetermined || current == .provisional {
                do { allowed = try await center.requestAuthorization(options: [.alert, .sound, .badge]) }
                catch { issue = "R. Eto couldn’t request notifications. Try again or check Settings." }
            } else {
                allowed = current == .authorized || current == .ephemeral
            }
            await refresh()
            if notificationDenied { notifications = false }
        }
        manager.backgroundNotificationsEnabled = allowed
        #if !FORK_NO_ICLOUD
        if !sync { SyncV2Bootstrap.applyMasterSwitch(false) }
        if sync || backup {
            let containerID = ICloudSharedZoneTransport.containerIdentifier
            let account = try? await CKContainer(identifier: containerID).accountStatus()
            guard !Task.isCancelled else { return false }
            if let problem = Self.accountIssue(account) {
                cloudUnavailable = true
                issue = problem
                return false
            }
            if sync {
                for (category, choice) in choices { UploadPolicy.setEnabled(category, choice) }
                if !SyncV2Bootstrap.isEnabled { SyncV2Bootstrap.applyMasterSwitch(true) }
                if !SyncV2Bootstrap.isMigrationRequested {
                    historyCount = await MigrationEngine.shared.unmigratedHistoryCount()
                }
            }
            if backup {
                backupReady = await Task.detached {
                    FileManager.default.url(forUbiquityContainerIdentifier: containerID) != nil
                }.value
                if !backupReady { issue = "Turn on iCloud Drive in Settings or continue without a backup." }
            }
        }
        #endif
        return issue == nil && historyCount == 0 && (!wantedNotifications || allowed)
    }

    static func accountIssue(_ account: CKAccountStatus?) -> LocalizedStringKey? {
        switch account {
        case .available: nil
        case .noAccount: "Sign in to your Apple Account in Settings, then try again."
        case .restricted: "iCloud access is restricted on this device."
        default: "R. Eto couldn’t reach iCloud. Check your connection and try again."
        }
    }
}

struct EtoCloudSetup: View {
    @ObservedObject var options: EtoSetupOptions
    let revisiting: Bool
    @Environment(\.scenePhase) private var phase
    @State private var showBackup = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            #if FORK_NO_ICLOUD
            Label("iCloud isn’t available in this build. You can still save a local backup.", systemImage: "icloud.slash")
            #else
            choice("iCloud Sync", "Sync new chats and selected data across your devices.",
                   "icloud.fill", .blue, $options.sync)
            if options.sync {
                DisclosureGroup("Choose what to sync") {
                    ForEach(UploadPolicy.Category.allCases, id: \.self) { category in
                        Toggle(LocalizedStringKey(category.displayName), isOn: Binding(
                            get: { options.choices[category] ?? false },
                            set: { options.choices[category] = $0 }
                        ))
                    }
                    Text("Files over \\(ByteCountFormatter.string(fromByteCount: Int64(UploadPolicy.maxFileSizeBytes), countStyle: .file)) are skipped.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding(.leading, 40)
            }
            Divider()
            choice("iCloud Drive Backup", "Save chats and memory once when setup finishes. No backup password or account credentials.",
                   "externaldrive.fill", .indigo, $options.backup)
            Divider()
            #endif
            choice("Background Tasks", "Keep tasks and spoken replies going when you leave R. Eto.",
                   "arrow.triangle.2.circlepath", .teal, $options.background)
            if options.background && options.refreshStatus != .available {
                settings("Background App Refresh is off. iOS may pause updates.", notifications: false)
            }
            Divider()
            choice("Notifications", "Know when a task starts or finishes.",
                   "bell.badge.fill", .red, $options.notifications)
            if options.notificationDenied {
                settings("Notifications are off in iOS.", notifications: true)
            }
            #if FORK_NO_ICLOUD
            backupLink
            #else
            if revisiting { backupLink }
            #endif
        }
        .disabled(options.applying)
        .onAppear { options.prepare(revisiting: revisiting) }
        .onReceive(NotificationCenter.default.publisher(for: ProtectedDataGate.didOpen)) { _ in
            options.prepare(revisiting: revisiting)
        }
        .task(id: phase) { if phase == .active { await options.refresh() } }
        .sheet(isPresented: $showBackup) {
            NavigationStack {
                BackupAndRestoreView()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showBackup = false } } }
            }
        }
    }

    private var backupLink: some View {
        Button("Back Up or Restore") { showBackup = true }
            .frame(maxWidth: .infinity, minHeight: 44)
    }

    private func choice(_ title: LocalizedStringKey, _ detail: LocalizedStringKey,
                        _ symbol: String, _ color: Color, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.title2).foregroundStyle(color).frame(width: 30).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline)
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .tint(EtoPalette.accentColor)
    }

    private func settings(_ detail: LocalizedStringKey, notifications: Bool) -> some View {
        HStack {
            Text(detail).font(.footnote).foregroundStyle(.secondary)
            Spacer()
            Button("Settings") {
                let path = notifications ? UIApplication.openNotificationSettingsURLString : UIApplication.openSettingsURLString
                if let url = URL(string: path) { UIApplication.shared.open(url) }
            }
        }
    }
}
