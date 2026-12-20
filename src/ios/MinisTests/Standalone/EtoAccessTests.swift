#!/usr/bin/env swift
// Run real authorization mappings, contact formatting and cloud opt-in
// against synthetic fixtures. No contact store, CloudKit or defaults writes.
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
func source(_ name: String) throws -> String {
    try String(contentsOf: root.appendingPathComponent("Fork/Welcome/\(name).swift"), encoding: .utf8)
}
let access = try source("EtoAccess")
let contacts = try source("EtoContacts")
let cloud = try source("EtoCloudSetup")
let statuses = access[access.range(of: "    enum Status {")!.lowerBound..<access.range(of: "    private let location")!.lowerBound]
let format = contacts[contacts.range(of: "    static func format(")!.lowerBound...]
let setup = cloud[cloud.range(of: "@MainActor")!.lowerBound..<cloud.range(of: "struct EtoCloudSetup: View")!.lowerBound]
let script = """
import Foundation
import Contacts
import Combine
enum EKAuthorizationStatus { case fullAccess, denied, restricted, notDetermined, writeOnly }
enum Access { case authorized, limited, denied, restricted, notDetermined }
typealias CNAuthorizationStatus = Access
typealias PHAuthorizationStatus = Access
\(statuses)
enum EtoContacts {
    enum Field { case name, email, phone }
\(format)
typealias LocalizedStringKey = String
enum ProtectedDataGate { static var isAvailable = true }
enum ICloudSharedZoneTransport { static let containerIdentifier = "fixture" }
enum SyncV2Bootstrap {
    static var isEnabled = false
    static var isMigrationRequested = false
    static func applyMasterSwitch(_ on: Bool) { isEnabled = on }
}
enum UploadPolicy {
    enum Category: CaseIterable { case memory, chatSessions }
    static var choices: [Category: Bool] = [:]
    static func isEnabled(_ category: Category) -> Bool { category == .chatSessions }
    static func setEnabled(_ category: Category, _ choice: Bool) { choices[category] = choice }
}
enum CKAccountStatus { case available, noAccount, restricted, temporarilyUnavailable }
struct CKContainer {
    static var answer = CKAccountStatus.noAccount
    let identifier: String
    func accountStatus() async throws -> CKAccountStatus { Self.answer }
}
struct FileManager {
    static let `default` = FileManager()
    static var driveAvailable = true
    func url(forUbiquityContainerIdentifier: String) -> URL? {
        Self.driveAvailable ? URL(fileURLWithPath: "/fixture") : nil
    }
}
struct UIApplication {
    static let shared = UIApplication()
    var backgroundRefreshStatus = 0
}
final class MigrationEngine {
    static let shared = MigrationEngine()
    var count = 0
    func unmigratedHistoryCount() async -> Int { count }
}
final class BackgroundKeepAliveManager {
    static let shared = BackgroundKeepAliveManager()
    var backgroundSpeakEnabled = false
    var enhancedBackgroundEnabled = false { didSet { if enhancedBackgroundEnabled { backgroundSpeakEnabled = true } } }
    var continuedProcessingPreferred = false
    var backgroundNotificationsEnabled = false
}
final class UNUserNotificationCenter {
    enum Status { case notDetermined, authorized, denied, provisional, ephemeral }
    enum Option { case alert, sound, badge }
    static let center = UNUserNotificationCenter()
    static func current() -> UNUserNotificationCenter { center }
    var authorizationStatus = Status.notDetermined
    var requests = 0
    func notificationSettings() async -> UNUserNotificationCenter { self }
    func requestAuthorization(options: [Option]) async throws -> Bool {
        requests += 1
        authorizationStatus = .authorized
        return true
    }
}
\(setup)
""" + #"""

precondition(Status.eventKit(.fullAccess).canRead)
precondition(Status.eventKit(.notDetermined) == .available)
precondition(Status.eventKit(.writeOnly) == .available)
precondition(Status.eventKit(.restricted) == .restricted)
precondition(Status.eventKit(.denied) == .settings)
for convert in [Status.contacts, Status.photos] {
    precondition(convert(.notDetermined) == .available && convert(.authorized) == .enabled)
    precondition(convert(.limited) == .limited && convert(.limited).canRead)
    precondition(convert(.restricted) == .restricted && !convert(.restricted).canRead)
    precondition(convert(.denied) == .settings && !convert(.denied).canRead)
}
print("PASS Calendar, Reminders, Contacts and Photos authorization states")
let contact = CNMutableContact()
contact.givenName = "Sample"
contact.emailAddresses = [CNLabeledValue(label: nil, value: "sample@example.org" as NSString)]
contact.phoneNumbers = [CNLabeledValue(label: nil, value: CNPhoneNumber(stringValue: "5551234"))]
let context = try EtoContacts.format([contact], field: .name, limited: false)
precondition(context.contains("Sample") && !context.contains("555") && !context.contains("@"))
let phone = try EtoContacts.format([contact], field: .phone, limited: true)
let email = try EtoContacts.format([contact], field: .email, limited: false)
precondition(phone.contains("555") && !phone.contains("@"))
precondition(email.contains("@") && !email.contains("555"))
let many = try EtoContacts.format(Array(repeating: contact, count: 7), field: .email, limited: true)
let data = try JSONSerialization.jsonObject(with: Data(many.utf8)) as! [String:Any]
precondition((data["matches"] as! [Any]).count == 5 && !many.contains("@"))
precondition(data["limited_access"] as? Bool == true && data["more_matches"] as? Bool == true)
print("PASS selected fields, ambiguity, limited results and contact cap")
let setup = EtoSetupOptions()
setup.prepare(revisiting: false)
let manager = BackgroundKeepAliveManager.shared
let center = UNUserNotificationCenter.current()
precondition(setup.sync && setup.backup && setup.background && setup.notifications)
precondition(!manager.enhancedBackgroundEnabled && center.requests == 0 && UploadPolicy.choices.isEmpty)
for state in [CKAccountStatus.restricted, .noAccount, .temporarilyUnavailable] {
    CKContainer.answer = state
    let ready = await setup.apply()
    precondition(!ready && setup.issue != nil && !SyncV2Bootstrap.isEnabled && !setup.backupReady)
    precondition(center.requests == 1 && manager.backgroundNotificationsEnabled && manager.enhancedBackgroundEnabled)
}
CKContainer.answer = .available
ProtectedDataGate.isAvailable = false
let locked = await setup.apply()
precondition(!locked && UploadPolicy.choices.isEmpty)
ProtectedDataGate.isAvailable = true
let accepted = await setup.apply()
precondition(accepted && SyncV2Bootstrap.isEnabled && setup.backupReady && setup.issue == nil)
precondition(UploadPolicy.choices == [.memory: false, .chatSessions: true])
let replay = EtoSetupOptions()
replay.prepare(revisiting: true)
precondition(replay.sync && !replay.backup)
center.authorizationStatus = .denied
let declined = await replay.apply()
precondition(!declined && !replay.notifications && !manager.backgroundNotificationsEnabled && center.requests == 1)
setup.background = false
setup.notifications = false
setup.sync = false
setup.backup = false
let optedOut = await setup.apply()
precondition(optedOut && !SyncV2Bootstrap.isEnabled && !setup.backupReady && !manager.enhancedBackgroundEnabled && !manager.backgroundSpeakEnabled)
print("PASS recommendations, notification refusal, iCloud availability, protected data, replay and opt-out")
center.authorizationStatus = .notDetermined
FileManager.driveAvailable = false
setup.sync = true
setup.backup = true
let missingDrive = await setup.apply()
precondition(!missingDrive && setup.issue != nil && !setup.cloudUnavailable && !setup.backupReady)
precondition(SyncV2Bootstrap.isEnabled && center.requests == 1 && !manager.backgroundNotificationsEnabled)
FileManager.driveAvailable = true
MigrationEngine.shared.count = 4
let historyPending = await setup.apply()
precondition(!historyPending && setup.backupReady && setup.issue == nil && setup.historyCount == 4)
SyncV2Bootstrap.isMigrationRequested = true
let withHistory = await setup.apply()
precondition(withHistory && setup.historyCount == 0 && center.requests == 1)
print("PASS independent Drive failure, history review and no notification prompt on opt-out")
"""#
let temp = FileManager.default.temporaryDirectory.appendingPathComponent("eto-access-\(UUID().uuidString).swift")
try script.write(to: temp, atomically: true, encoding: .utf8)
defer { try? FileManager.default.removeItem(at: temp) }
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
task.arguments = [temp.path]
try task.run()
task.waitUntilExit()
exit(task.terminationStatus)
