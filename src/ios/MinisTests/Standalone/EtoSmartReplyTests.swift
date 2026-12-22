// Exercise the real context filter independently of Apple Intelligence availability.
import Foundation
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
let source = try String(contentsOf: root.appendingPathComponent("Fork/Threads/EtoSmartReply.swift"), encoding: .utf8)
let code = """
import Foundation
enum Role { case user, assistant, compactDivider, systemInfo }
struct Block {
    enum Kind { case text, tool, thinking }
    let kind: Kind
    let content: String
}
struct ChatMessage {
    let id = UUID()
    let timestamp = Date()
    var role: Role
    var content = ""
    var blocks: [Block] = []
    var isQueued = false
    var isCompactedHistory = false
    var error: String?
}
""" + "\n" + source.components(separatedBy: "import UIKit")[1].components(separatedBy: "#if !targetEnvironment")[0] + """
}
@MainActor func check() {
    let question = ChatMessage(role: .assistant, blocks: [
        Block(kind: .thinking, content: "internal"), Block(kind: .tool, content: "private"),
        Block(kind: .text, content: "Which one?")])
    let user = ChatMessage(role: .user, content: "Hello")
    func snapshot(_ items: [ChatMessage]) -> EtoSmartReply? {
        EtoSmartReply(thread: "test", name: "Eto", messages: items)
    }
    precondition(snapshot([user]) == nil)
    precondition(snapshot([question, user]) == nil)
    let recent = snapshot([user, ChatMessage(role: .compactDivider), user, question,
                           ChatMessage(role: .systemInfo, content: "notice"),
                           ChatMessage(role: .user, content: "queued", isQueued: true)])
    precondition(recent?.lines.map { $0.text } == ["Hello", "Which one?"])
    precondition(snapshot(Array(repeating: question, count: 25))?.lines.count == 6)
    precondition(EtoSmartReply(thread: nil, name: "Eto", messages: [question]) == nil)
    print("PASS bounded visible context, turn direction, queue, tools and compaction")
}
check()
"""
let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("keyboard-\(UUID()).swift")
try code.write(to: tmp, atomically: true, encoding: .utf8)
defer { try? FileManager.default.removeItem(at: tmp) }
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
process.arguments = ["-swift-version", "6", tmp.path]
try process.run()
process.waitUntilExit()
exit(process.terminationStatus)
