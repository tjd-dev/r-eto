// Exercise the thread-list handoff without microphone or model access.
import Foundation
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
let source = try String(contentsOf: root.appendingPathComponent("Fork/Duo/EtoRail.swift"), encoding: .utf8)
let code = """
import Foundation
final class EtoWalkie {}
@MainActor final class EtoMainChat {
    static let shared = EtoMainChat()
    var openId = "main"
    func isMain(_ thread: String?) -> Bool { thread == openId }
}
@MainActor final class SessionLockStore {
    static let shared = SessionLockStore()
    var locked = false
    func isVisuallyLocked(_ thread: String) -> Bool { locked }
}
@MainActor enum EtoThreads {
    static var opened: [String] = []
    static func open(_ id: String) { opened.append(id) }
}
@MainActor enum MinisToast {
    static var count = 0
    static func show(_ text: String, systemImage: String) { count += 1 }
}
func AppLocalized(_ text: String) -> String { text }
final class ComposerActionChannel {
    enum Action { case walkieMessage(String) }
    var sent: [String] = []
    func send(_ action: Action) -> Bool {
        if case .walkieMessage(let text) = action { sent.append(text) }
        return true
    }
}
""" + "\n" + source.components(separatedBy: "import SwiftUI")[1]
    .components(separatedBy: "struct EtoRailDestinations")[0]
    .replacingOccurrences(of: ": ObservableObject", with: "")
    .replacingOccurrences(of: "@Published ", with: "") + """
let rail = EtoRailState()
let channel = ComposerActionChannel()
rail.draft = ("new", "Timer trial")
precondition(rail.takeDraft(for: "other") == nil)
precondition(rail.takeDraft(for: "new") == "Timer trial")
precondition(rail.takeDraft(for: "new") == nil)
rail.submit("one", to: "main")
rail.deliver(to: "other", actions: channel)
precondition(channel.sent.isEmpty)
rail.deliver(to: "main", actions: channel)
rail.deliver(to: "main", actions: channel)
precondition(channel.sent == ["one"])
rail.submit("two", to: "main")
SessionLockStore.shared.locked = true
rail.deliver(to: "main", actions: channel)
rail.submit("three", to: "main")
SessionLockStore.shared.locked = false
rail.deliver(to: "main", actions: channel)
precondition(EtoThreads.opened == ["main", "main"])
rail.submit("four", to: "main")
rail.discard(for: "main")
rail.deliver(to: "main", actions: channel)
precondition(channel.sent == ["one"] && MinisToast.count == 2)
print("PASS single delivery, wrong thread, lock and dismissal")
"""
let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("rail-\(UUID()).swift")
try code.write(to: tmp, atomically: true, encoding: .utf8)
defer { try? FileManager.default.removeItem(at: tmp) }
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
process.arguments = ["-swift-version", "6", tmp.path]
try process.run()
process.waitUntilExit()
exit(process.terminationStatus)
