#!/usr/bin/env swift
// Run the real profile merger, SOUL parser and calendar dispatcher against
// in-memory fixtures. No device data or permission prompts.
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
func source(_ path: String) throws -> String {
    try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
}
let welcome = try source("Fork/Welcome/EtoWelcome.swift")
guard let stepStart = welcome.range(of: "struct EtoWelcome: View {"),
      let stepEnd = welcome.range(of: "    @State private var step: Step") else {
    fatalError("Could not locate onboarding steps")
}
let steps = welcome[stepStart.upperBound..<stepEnd.upperBound]
let choices = try source("Fork/Diagnostics/EtoToolReportingChoice.swift")
precondition(welcome.components(separatedBy: "EtoDiagnosticsSetup()").count == 2)
precondition(welcome.components(separatedBy: "go(.diagnostics)").count == 3)
precondition(welcome.contains("if diagnosticsOnly { finish() } else { go(.access) }"))
precondition(choices.contains("reports.setEnabled($0)") && choices.contains("$logging.isEnabled"))
precondition(!choices.contains("setEnabled(true)") && !choices.contains("logging.isEnabled = true"))
print("PASS both Claude choices lead to optional diagnostics, separate from device logging")

let soul = try source("Agent/Session/SoulStore.swift")
let calendar = try source("Fork/Welcome/EtoCalendar.swift")
let profile = try source("Fork/Welcome/EtoProfile.swift")
guard let first = soul.range(of: "struct SoulMetadata: Equatable"),
      let end = soul.range(of: "/// Result of a SOUL.md body length check"),
      let lookup = calendar.range(of: "    @MainActor\n    static func events(") else {
    fatalError("Could not locate production sources")
}
let script = """
import Foundation
enum EtoFriends { static var supported = false }
@propertyWrapper struct State<Value> {
    var wrappedValue: Value
    init(initialValue: Value) { wrappedValue = initialValue }
}
struct Flow {
\(steps)
    func checkStart(upgrading: Bool) {
        precondition(diagnosticsOnly == upgrading)
        precondition(step == (upgrading ? .diagnostics : .welcome))
    }
    mutating func check(supported: Bool) {
        EtoFriends.supported = supported
        step = .profile
        precondition(steps.count == (supported ? 6 : 5))
        step = steps[stepIndex + 1]
        if supported {
            precondition(step == .claude)
            step = steps[stepIndex + 1]
        }
        precondition(step == .diagnostics)
        step = steps[stepIndex + 1]
        precondition(step == .access && stepIndex == steps.count - 1)
        step = steps[stepIndex - 1]
        precondition(step == .diagnostics)
        step = steps[stepIndex - 1]
        precondition(step == (supported ? .claude : .profile))
    }
}
let previous = Flow.diagnosticsRevision - 1
Flow(completedRevision: previous) {}.checkStart(upgrading: true)
Flow(completedRevision: previous - 1) {}.checkStart(upgrading: false)
Flow(revisiting: true, completedRevision: previous) {}.checkStart(upgrading: false)
var flow = Flow {}
flow.checkStart(upgrading: false)
print("PASS only upgrades from the previous setup skip straight to diagnostics")
flow.check(supported: false)
flow.check(supported: true)
print("PASS Claude disclosure appears once on supported devices and Back follows the visible steps")
enum SoulIconImage { static func isDataURI(_ s: String) -> Bool { false } }
enum SoulDiag { static func logOnChange(_ key: String, _ value: String, warn: Bool, _ message: String) {} }
\(soul[first.lowerBound..<end.lowerBound])
\(profile)
@MainActor final class OffloadPermissionManager {
    static let shared = OffloadPermissionManager()
    enum Decision { case allowed, denied(String) }
    var decision = Decision.allowed
    var checks = 0
    func checkPermission(for name: String, sessionId: String?, fullCommand: String) async -> Decision {
        precondition(name == "apple-calendar" && sessionId == "test")
        checks += 1
        return decision
    }
}
@MainActor struct EKEventStore {
    enum Entity { case event }
    enum Status { case notDetermined, fullAccess, writeOnly, denied }
    static var status = Status.notDetermined
    static var requests = 0
    static func authorizationStatus(for entity: Entity) -> Status { status }
    func requestFullAccessToEvents() async throws -> Bool { Self.requests += 1; return false }
}
func eto_calendar_events(_ start: Date, _ end: Date) -> String? { "test events" }
enum EtoCalendar {
\(calendar[lookup.lowerBound...])
""" + #"""

let initial = EtoProfile(.default)
precondition(initial.name.isEmpty && initial.displayName == "Eto")
var draft = initial
draft.name = "  Nova  "
draft.style = "Friendly\nand concise"
var file = SoulFile(metadata: .default, body: "Existing preferences\n")
file.metadata.icon = "🌙"
file.metadata.lang = "fr"
draft.applyChanges(from: initial, to: &file)
let saved = SoulMDParser.parse(SoulMDParser.serialize(file))
precondition(saved.metadata.name == "Nova" && saved.metadata.style == "Friendly and concise")
precondition(saved.metadata.icon == "🌙" && saved.metadata.lang == "fr" && saved.body == file.body)
file.metadata.name = "Synced"
draft.name = ""
draft.applyChanges(from: initial, to: &file)
precondition(file.metadata.name == "Synced")
print("PASS profile round trip, single-line metadata, concurrent edits")

@MainActor func ask(_ start: String = "2026-12-21", _ end: String = "2026-12-28") async throws -> Bool {
    try await EtoCalendar.events(start: start, end: end, sessionID: "test").1
}
let gate = OffloadPermissionManager.shared
for pair in [("2026-12-21", "2026-12-21"), ("2026-12-28", "2026-12-21"),
             ("2026-02-29", "2026-03-01"), ("2026-03-01", "2026-04-02")] {
    let ok = try await ask(pair.0, pair.1)
    precondition(!ok && gate.checks == 0)
}
gate.decision = .denied("No")
let blocked = try await ask()
precondition(!blocked && EKEventStore.requests == 0)
gate.decision = .allowed
let declined = try await ask()
precondition(!declined && EKEventStore.requests == 1)
EKEventStore.status = .denied
let denied = try await ask()
precondition(!denied && EKEventStore.requests == 1)
EKEventStore.status = .fullAccess
let week = try await ask()
let dst = try await ask("2026-03-01", "2026-04-01")
precondition(week && dst && EKEventStore.requests == 1)
print("PASS calendar date ranges, Eto permission, iOS refusal and authorized read")
"""#
let temp = FileManager.default.temporaryDirectory.appendingPathComponent("eto-\(UUID().uuidString).swift")
try script.write(to: temp, atomically: true, encoding: .utf8)
defer { try? FileManager.default.removeItem(at: temp) }
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
task.arguments = ["-D", "ETO_FRIENDS", temp.path]
try task.run()
task.waitUntilExit()
if task.terminationStatus != 0 { throw CocoaError(.executableRuntimeMismatch) }
