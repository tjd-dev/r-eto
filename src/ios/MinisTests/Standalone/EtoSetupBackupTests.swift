#!/usr/bin/env swift
// Exercise the setup backup and the actual verified file copy in a scratch
// directory. Substitute the export data, iCloud container and app services.
import Foundation

let ios = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
let setup = try String(contentsOf: ios.appendingPathComponent("Fork/Welcome/EtoSetupBackup.swift"), encoding: .utf8)
let lookup = "fm.url(forUbiquityContainerIdentifier: identifier)"
precondition(setup.contains(lookup))
let delivery = try String(contentsOf: ios.appendingPathComponent("Agent/Backup/BackupDelivery.swift"), encoding: .utf8)
let copyStart = delivery.range(of: "    nonisolated static func copyToMountedFolder(")!.lowerBound
let copyEnd = delivery.range(of: "\n    }", range: copyStart..<delivery.endIndex)!.upperBound

let script = #"""
import Foundation

enum Fixture {
  static let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  static var container: URL? = root.appendingPathComponent("cloud")
  static var truncate = false
}
struct Log { func info(_ text: String) {} }
let logger = Log()
func AppLocalized(_ s: String) -> String { s }
enum BackupCategory: String { case chats, memory, providers }
enum BackupExportJournal {
  static var busy = false
  static func interrupted() -> Int? { busy ? 1 : nil }
}
enum ICloudSharedZoneTransport { static let containerIdentifier = "fake" }
@MainActor class BackupHistory {
  static let shared = BackupHistory()
  var success: Bool?
  var failed = false
  struct Dest {
    var name: String
    var succeeded: Bool
    var detail: String?
  }
  func begin(backupId: String, categories: [String], encrypted: Bool) -> UUID {
    precondition(categories == ["chats", "memory"])
    return UUID()
  }
  func fail(_ id: UUID, message: String) { failed = true }
  func log(_ id: UUID, _ line: String, isProblem: Bool) {}
  func setBackupId(_ id: UUID, _ key: String) {}
  func finish(
    _ id: UUID, totalBytes: Int, skippedFiles: Int, packageName: String, destinations: [Dest]
  ) {
    success = destinations[0].succeeded
  }
}
@MainActor class BackupRunController {
  static let shared = BackupRunController()
  var currentToken = UUID()
  var task: Task<Void, Never>?
  var runningRecordId: UUID?
  var isRunning: Bool { task != nil }
  func attach(recordId: UUID) { runningRecordId = recordId }
  func update(status: String) {}
  func started(task: Task<Void, Never>) -> Bool {
    self.task = task
    return true
  }
  func finished(token: UUID) { task = nil }
}
actor BackupExporter {
  struct Options {
    var categories: Set<BackupCategory>
    var includeCredentials: Bool
  }
  struct Summary {
    var packageURL: URL
    var totalBytes = 3
    var skippedFiles = 0
  }
  func export(
    options: Options, onBackupId: @Sendable (String) -> Void, progress: @Sendable (String) -> Void
  ) async throws -> Summary {
    precondition(!options.includeCredentials && !options.categories.contains(.providers))
    let url = Fixture.root.appendingPathComponent("test.minisbak")
    try Data([1, 2, 3]).write(to: url)
    return Summary(packageURL: url)
  }
}
enum MountedFolderCoordinator {
  static func requireWritable(_ u: URL) throws {}
  static func copy(from: URL, to: URL) throws {
    if Fixture.truncate {
      try Data([1]).write(to: to)
    } else {
      try FileManager.default.copyItem(at: from, to: to)
    }
  }
}

enum BackupDelivery {
    static func moveToVisibleStorage(_ url: URL) throws -> URL { url }
\#(delivery[copyStart..<copyEnd])
}
\#(setup.replacingOccurrences(of: lookup, with: "Fixture.container"))
let root = Fixture.root
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: root) }
@MainActor func run() async {
  let h = BackupHistory.shared
  let r = BackupRunController.shared
  BackupExportJournal.busy = true
  EtoSetupBackup.start()
  precondition(h.failed && !r.isRunning)
  BackupExportJournal.busy = false
  h.failed = false
  for n in 0...2 {
    h.success = nil
    if n == 2 { Fixture.container = nil }
    Fixture.truncate = n == 1
    EtoSetupBackup.start()
    await r.task?.value
    precondition(!r.isRunning && !h.failed && h.success == (n == 0))
    let url = root.appendingPathComponent("cloud/Documents/Backups/test.minisbak")
    let bytes = try! Data(contentsOf: url)
    precondition(bytes == Data([1, 2, 3]))
  }
  print(
    "PASS separate backup, credential exclusion, interrupted export, verified copy, truncated copy, missing iCloud Drive, prior copy retained"
  )
}
await run()

"""#
let temp = FileManager.default.temporaryDirectory.appendingPathComponent("eto-backup-\(UUID().uuidString).swift")
try script.write(to: temp, atomically: true, encoding: .utf8)
defer { try? FileManager.default.removeItem(at: temp) }
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
task.arguments = [temp.path]
try task.run()
task.waitUntilExit()
exit(task.terminationStatus)
