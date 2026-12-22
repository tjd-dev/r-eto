#!/usr/bin/env swift
// Run with swift MinisTests/Standalone/EtoStationeryTests.swift from src/ios.
// Exercise the same decoder and examples the app uses, with no chat or device state.
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
let decoder = try String(contentsOf: root.appendingPathComponent("Fork/Stationery/EtoStationery.swift"), encoding: .utf8)
let splitter = try String(contentsOf: root.appendingPathComponent("Agent/Markdown/MarkdownSegments.swift"), encoding: .utf8)
let test = splitter + "\n" + decoder + ##"""


func fence(_ json: String) -> String { "```eto\n" + json + "\n```" }
func card(_ text: String) -> EtoStationery {
    guard case .card(let card) = EtoStationery.presentation(text) else { fatalError("Expected card for \(text)") }
    return card
}
func fallback(_ text: String) {
    guard case .markdown = EtoStationery.presentation(text) else { fatalError("Expected Markdown for \(text)") }
}

let examples = EtoStationery.instructions.split(separator: "\n").filter { $0.hasPrefix("{") }.map(String.init)
precondition(examples.count == 6)
let cards = examples.map { card(fence($0)) }
guard case .recipe(let summary, let servings, let ingredients, let steps) = cards[0].content,
      case .reminder(let due, let notes) = cards[1].content,
      case .table(let columns, let rows) = cards[2].content,
      case .calendar(let events) = cards[3].content,
      case .abstract(_, _, let findings, _) = cards[4].content,
      case .chart(.line, let unit, let points) = cards[5].content else { fatalError("Examples out of sync") }
precondition(summary != nil && servings == 1 && ingredients.count == 1 && steps.count == 1)
precondition(due != nil && notes != nil && columns.count == rows[0].count)
precondition(events[0].location == "Office" && findings == "Results")
precondition(unit == "km" && points.map(\.label) == ["Mon", "Tue"] && points.map(\.value) == [2, 4])
print("PASS all six system prompt examples")

let reminder = #"{"type":"reminder","title":"Read ``` today ☕️"}"#
let source = "[Source](https://example.org) · [File](minis://workspace/file.pdf)"
let original = "\n" + fence(reminder) + "\n\n" + source
let longNotes = String(repeating: "Details ", count: 520)
let longCard = fence(#"{"type":"reminder","title":"Review","notes":"\#(longNotes)"}"#)
let segments = splitMarkdownIntoSegments(longCard + "\n\n" + source, targetSize: 4_000)
precondition(segments.count == 2 && segments[1] == source)
guard case .reminder(nil, let savedNotes) = card(segments[0]).content else { fatalError("Split fence") }
precondition(savedNotes == longNotes.trimmingCharacters(in: .whitespaces))
let stored = try JSONEncoder().encode(["result": original])
let restored = try JSONDecoder().decode([String: String].self, from: stored)["result"]!
let reply = card(restored.replacingOccurrences(of: "\n", with: "\r\n"))
precondition(reply.trailingMarkdown == source && reply.title == "Read ``` today ☕️")
guard case .reminder(nil, nil) = reply.content else { fatalError("Optional fields") }
let unfinished = "```eto\n" + reminder + "\n``"
guard case .composing = EtoStationery.presentation(unfinished, streaming: true) else { fatalError("Partial stream") }
guard case .card = EtoStationery.presentation(unfinished + "`", streaming: true) else { fatalError("Complete stream") }
fallback(unfinished)
fallback("Example\n" + fence(reminder))
fallback("```json\n" + reminder + "\n```")
fallback(reminder)
fallback(fence("not JSON"))
fallback(fence(#"{"title":"Book","type":"unknown"}"#))
fallback(fence(#"{"type":"reminder","title":"  "}"#))
fallback(fence(#"{"type":"reminder","title":"Book","due":false}"#))
fallback(fence(#"{"type":"reminder","title":"Book","action":"execute"}"#))
fallback(fence(reminder + String(repeating: " ", count: 16_384)))
print("PASS persistence, links, streams, ordinary Markdown and unsupported payloads")

fallback(fence(#"{"type":"recipe","title":"Soup","ingredients":[],"steps":["Stir"]}"#))
func soup(_ servings: String) -> String {
    fence(#"{"type":"recipe","title":"Soup"\#(servings),"ingredients":["Water"],"steps":["Stir"]}"#)
}
// Cards saved before the dial existed have no servings.
guard case .recipe(_, nil, _, _) = card(soup("")).content,
      case .recipe(_, 4, _, _) = card(soup(#","servings":"4""#)).content else { fatalError("Servings") }
for invalid in ["0", "101", "2.5", "true", "null", #""a few""#] { fallback(soup(#","servings":\#(invalid)"#)) }
fallback(fence(#"{"type":"calendar","title":"Today","events":[{"name":"A","when":"9 AM"},{"name":"B"}]}"#))
fallback(fence(#"{"type":"abstract","title":"A","findings":"Results"}"#))
fallback(fence(#"{"type":"table","title":"A","columns":["B","C"],"rows":[["1"]]}"#))
fallback(fence(#"{"type":"table","title":"A","columns":["B"],"rows":[[2]]}"#))
func chart(_ points: String) -> String {
    fence(#"{"type":"chart","style":"bar","title":"Net","points":[\#(points)]}"#)
}
let bar = chart(#"{"label":"A","value":-1.25},{"label":"B","value":0}"#)
guard case .chart(.bar, nil, let bars) = card(bar).content else { fatalError("Bar chart") }
precondition(bars.map(\.value) == [-1.25, 0])
for invalid in ["true", "null", "NaN", "1e500", "1e200", #""2""#] {
    fallback(chart(#"{"label":"A","value":1},{"label":"B","value":\#(invalid)}"#))
}
fallback(chart(#"{"label":"A","value":1},{"label":" A ","value":2}"#))
fallback(chart(#"{"label":"A","value":1}"#))
fallback(chart((1...61).map { #"{"label":"\#($0)","value":1}"# }.joined(separator: ",")))
print("PASS malformed rows, incomplete records and invalid chart data")
"""##

let url = FileManager.default.temporaryDirectory.appendingPathComponent("eto-stationery-\(UUID().uuidString).swift")
try test.write(to: url, atomically: true, encoding: .utf8)
defer { try? FileManager.default.removeItem(at: url) }
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
process.arguments = [url.path]
try process.run()
process.waitUntilExit()
exit(process.terminationStatus)
