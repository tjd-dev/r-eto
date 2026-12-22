// Exercise the actual post, deadline and word-wrapping code without UIKit.
import Foundation
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
let source = try String(contentsOf: root.appendingPathComponent("Fork/Threads/EtoBoard.swift"), encoding: .utf8)
let post = source[source.range(of: "struct EtoBoardPost")!.lowerBound..<source.range(of: "/// A board")!.lowerBound]
let rows = source[source.range(of: "static func rows")!.lowerBound..<source.range(of: "private struct Turn")!.lowerBound]
let code = """
import Foundation
func AppLocalized(_ text: String) -> String { text }
\(post)
enum Board { \(rows) }
let start = Date(timeIntervalSince1970: 10)
let tea = EtoBoardPost(message: "Steep", next: "Pour", seconds: 30, now: start)!
precondition(tea.remaining(at: start) == 30)
precondition(tea.remaining(at: start.addingTimeInterval(29.9)) == 1)
precondition(tea.headline(at: start.addingTimeInterval(30)) == "Pour")
let note = EtoBoardPost(message: "More milk")!
let update = note.preservingTimer(from: tea, at: start.addingTimeInterval(12))
precondition(update.deadline == tea.deadline && update.next == tea.next)
precondition(note.preservingTimer(from: tea, at: start.addingTimeInterval(31)) == note)
precondition(EtoBoardPost(message: " ") == nil)
precondition(EtoBoardPost(message: "Tea", seconds: 0) == nil)
precondition(EtoBoardPost(message: "Tea", seconds: 86401) == nil)
precondition(EtoBoardPost(message: String(repeating: "x", count: 97)) == nil)
precondition(Board.rows("REMOVE THE TEA BAG", columns: 13).map { String($0) } == ["REMOVE THE", "TEA BAG"])
precondition(Board.rows("🍵🍵🍵", columns: 2).map { $0.count } == [2, 1])
print("PASS board timing, updates, input bounds and wrapping")
"""
let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("board-\(UUID()).swift")
try code.write(to: tmp, atomically: true, encoding: .utf8)
defer { try? FileManager.default.removeItem(at: tmp) }
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
process.arguments = ["-swift-version", "6", tmp.path]
try process.run()
process.waitUntilExit()
exit(process.terminationStatus)
