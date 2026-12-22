// Compile with swiftc -swift-version 6 -parse-as-library alongside the four
// Foundation files in Fork/Diagnostics. Uses an isolated folder and fake HTTP.
import Foundation

private actor Receiver {
    var bodies: [Data] = []
    let status: Int
    init(status: Int) { self.status = status }
    func accept(_ data: Data) -> Int {
        bodies.append(data)
        return status
    }
}

@main struct EtoToolReportsTests {
    @MainActor
    static func main() async throws {
        typealias Failure = EtoToolFailure
        let dir = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try await testAppEvents(dir)
        try testMisses()
        let receiver = Receiver(status: 503)
        let capture = EtoToolReports(directory: dir) { await receiver.accept($0) }
        let event = Failure(id: UUID(), build: 5, os: 27,
                            tool: .classify("homekit", action: "lights"),
                            reason: .home("invalid_args", action: "lights", missingRoom: true, missingValue: false),
                            duration: .init(seconds: 3))
        precondition(event.tool == .homekit_lights && event.reason == .missing_room)
        precondition(Failure.Tool.classify("private extension", action: "lights") == .other)
        precondition(Failure.Tool.classify("homekit", action: "Private lamp") == .homekit)
        precondition(Failure.Reason.home("Private error", action: nil, missingRoom: false, missingValue: false) == .execution)
        precondition(Failure.Reason.thrown(URLError(.timedOut)) == .timeout)
        precondition([0, 1, 5, 15].map { Failure.Duration(seconds: Double($0)) } == [.under1s, .from1to5s, .from5to15s, .over15s])
        precondition(!capture.enabled && capture.consent == nil)
        capture.record(event, under: UUID())
        precondition(capture.pendingCount == 0 && !FileManager.default.fileExists(atPath: dir.path))
        capture.setEnabled(true)
        let grant = capture.consent!
        capture.record(event, under: grant)
        try await Task.sleep(for: .milliseconds(100))
        let bodies = await receiver.bodies
        precondition(bodies.count == 1 && capture.pendingCount == 1)
        let json = try JSONSerialization.jsonObject(with: bodies[0]) as! [String: Any]
        precondition(Set(json.keys) == ["id","build","os","duration","tool","reason"])
        let accepted = Receiver(status: 204)
        let relaunched = EtoToolReports(directory: dir) { await accepted.accept($0) }
        precondition(relaunched.enabled && relaunched.pendingCount == 1)
        relaunched.flush()
        try await Task.sleep(for: .milliseconds(100))
        let retried = await accepted.bodies
        let decoded = try JSONDecoder().decode(Failure.self, from: retried[0])
        precondition(decoded == event && relaunched.lastSent != nil && relaunched.pendingCount == 0)
        for _ in 0..<55 { capture.record(event, under: grant) }
        precondition(capture.pendingCount == 50)
        let spool = dir.appendingPathComponent("pending.json")
        let original = try Data(contentsOf: spool)
        var saved = try JSONSerialization.jsonObject(with: original) as! [[String:Any]]
        for i in saved.indices { saved[i]["created"] = 0 }
        try JSONSerialization.data(withJSONObject: saved).write(to: spool)
        let expired = EtoToolReports(directory: dir) { _ in fatalError("sent expired report") }
        precondition(expired.pendingCount == 0)
        capture.setEnabled(false)
        precondition(capture.pendingCount == 0 && !FileManager.default.fileExists(atPath: dir.path))
        capture.setEnabled(true)
        capture.record(event, under: grant)
        precondition(capture.pendingCount == 0 && capture.consent != grant)
        capture.setEnabled(false)
        // Simulate a process killed between marker removal and queue deletion.
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try original.write(to: spool)
        let interrupted = EtoToolReports(directory: dir) { _ in fatalError("sent revoked report") }
        precondition(!interrupted.enabled && interrupted.pendingCount == 0)
        interrupted.setEnabled(true)
        precondition(interrupted.enabled && !FileManager.default.fileExists(atPath: spool.path))
        let restored = EtoToolReports(directory: dir) { _ in fatalError("restored revoked report") }
        precondition(restored.enabled && restored.pendingCount == 0)
        restored.setEnabled(false)
        print("PASS consent, wire format, bounded queue, retry, relaunch, expiration and interrupted revocation")
    }

    static func testMisses() throws {
        let grant = UUID()
        let offered = ["homekit", "calendar_events", "contacts_lookup"]
        let cases: [(String, EtoToolFailure.Tool)] = [
            ("Turn off the lights", .homekit_lights), ("Hey Eto, could you turn the living room lights off please?", .homekit_lights),
            ("Switch on the desk lamp.", .homekit_lights), ("Dim the lights in the kitchen to 30%", .homekit_lights),
            ("Are the kitchen lights on?", .homekit_get), ("What’s on my calendar tomorrow?", .calendar_events),
            ("Look up Jordan in my contacts", .contacts_lookup)
        ]
        for (request, tool) in cases {
            let check = EtoMissedTool(request: request, offered: offered, grant: grant)
            let result = check?.report(reply: "Done.", seconds: 1.7)
            precondition(result?.tool == tool && result?.reason == .no_tool_call, request)
            precondition(result?.duration == .from1to5s && check?.grant == grant)
            let data = try JSONEncoder().encode(result)
            let body = String(decoding: data, as: UTF8.self)
            precondition(!body.contains(request) && !body.contains("Done.") && !body.contains(grant.uuidString))
            for answer in ["Which room?", "Please specify a room.", "I need more information.", "  ", "Can you clarify？"] {
                precondition(check?.report(reply: answer, seconds: 1) == nil)
            }
            precondition(EtoMissedTool(request: request, offered: [], grant: grant) == nil)
            precondition(EtoMissedTool(request: request, offered: offered, grant: nil) == nil)
        }
        for request in ["How do I turn off the lights?", "Turn off the lights in 5 minutes", "Turn off the lights and lock the door",
                        "Never turn on the lamp", "Turn off the warning light", "I turned off the lights",
                        "Turn off the lights if I leave", "Tell me about a calendar", "Good night", "Turn off the lights\nExample"] {
            precondition(EtoMissedTool(request: request, offered: offered, grant: grant) == nil, request)
        }
        print("PASS missed-action recognition, exclusions, consent and privacy")
    }

    @MainActor
    static func testAppEvents(_ dir: URL) async throws {
        let events = EtoAppDiagnostics()
        let receiver = Receiver(status: 204)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data([1]).write(to: dir.appendingPathComponent("enabled"))
        let reports = EtoToolReports(directory: dir, events: events) { await receiver.accept($0) }
        precondition(!reports.enabled)
        events.log(category: "ChatStore", level: "ERROR")
        reports.setEnabled(true)
        events.log(category: "ChatStore", level: "WARN")
        events.log(category: "ChatStore", level: "ERROR", now: 1)
        events.log(category: "ChatStore", level: "ERROR", now: 300)
        events.log(category: "ChatStore", level: "ERROR", now: 301)
        events.log(category: "Voice", level: "CRIT")
        events.log(category: "Private device", level: "FAULT")
        events.incident(since: .distantPast, build: "5", os: "iOS 27.1")
        events.incident(since: Date(), build: "invalid", os: "iOS 27.1")
        events.incident(since: Date(), build: "5", os: "iOS 27.1")
        events.incident(since: Date(), build: "6", os: "27.2", hangSeconds: 6.5)
        for _ in 0..<100 {
            if await receiver.bodies.count == 6 && reports.pendingCount == 0 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        events.log(category: "Network", level: "ERROR")
        reports.setEnabled(false)
        events.log(category: "Network", level: "FAULT")
        events.incident(since: Date(), build: "5", os: "27")
        try await Task.sleep(for: .milliseconds(50))
        let bodies = await receiver.bodies
        precondition(bodies.count == 6)
        let results = try bodies.map { try JSONDecoder().decode(EtoToolFailure.self, from: $0) }
        precondition(results.filter { $0.reason == .app_error && $0.tool == .app_storage }.count == 2)
        precondition(results.contains { $0.tool == .app_voice && $0.reason == .app_critical })
        precondition(results.contains { $0.tool == .app_other && $0.reason == .app_fault })
        precondition(results.contains { $0.reason == .crash && $0.os == 27 && $0.build == 5 && $0.duration == .unknown })
        precondition(results.contains { $0.reason == .hang && $0.build == 6 && $0.duration == .from5to15s })
        precondition(!bodies.contains { String(decoding: $0, as: UTF8.self).contains("Private device") })
        precondition(Set(results.map(\.id)).count == results.count)
        print("PASS app areas, severity, coalescing, crash and hang windows, legacy consent and revocation")
    }
}
