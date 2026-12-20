#!/usr/bin/env swift
// Test the actual address field rules and favorite storage in a throwaway suite.
import Foundation

let ios = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
let source = try String(contentsOf: ios.appendingPathComponent("Fork/Duo/EtoBrowserStart.swift"), encoding: .utf8)
let end = source.range(of: "struct EtoBrowserStart: View")!.lowerBound
let logic = source[..<end].replacingOccurrences(of: #"@AppStorage("eto.browser.favorites")"#,
                                             with: #"@AppStorage("eto.browser.favorites", store: store)"#)
let script = """
import Foundation
import SwiftUI
let suite = "eto-test-" + UUID().uuidString
let store = UserDefaults(suiteName: suite)!
defer { store.removePersistentDomain(forName: suite) }
enum BrowserSiteIcon { static func host(_ address: String) -> String { URL(string: address)?.host ?? "" } }
\(logic)
""" + #"""

func resolve(_ input: String) -> URL? { EtoBrowserAddress.destination(input) }
precondition(resolve("  example.org/path?x=2#spot  ")?.absoluteString == "https://example.org/path?x=2#spot")
precondition(resolve("http://localhost:8080/a")?.port == 8080)
precondition(resolve("127.0.0.1:9000")?.host == "127.0.0.1")
precondition(resolve("https://example.org/a b")?.path == "/a b")
for input in ["weather", "C++ & iOS #1", "東京 の 天気", "where is example.org?", "one + two = three"] {
    let url = resolve(input)!
    precondition(url.host == "duckduckgo.com" && !url.absoluteString.contains("+"))
    precondition(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems == [URLQueryItem(name: "q", value: input)])
}
for input in [" ", "file:///test", "javascript:alert(1)", "custom://example.org", "https://",
              "https://person:pass@example.com", "person@example.com", "mailto:name@example.com", "/local/file"] {
    precondition(resolve(input) == nil, "Unexpected navigation for \(input)")
}
print("PASS web addresses, explicit search, query encoding and rejected inputs")

@MainActor func checkFavorites() {
    let favorites = EtoBrowserFavorites()
    precondition(favorites.items.count == 4)
    for item in favorites.items { favorites.toggle(item.url, title: item.title) }
    precondition(EtoBrowserFavorites().items.isEmpty)
    let url = URL(string: "https://example.org/docs")!
    favorites.toggle(url, title: "")
    favorites.toggle(URL(string: "file:///test")!, title: "Ignore")
    let saved = EtoBrowserFavorites().items
    precondition(saved.count == 1 && saved.first?.url == url && saved.first?.title == "example.org")
    favorites.toggle(url, title: "Updated")
    precondition(favorites.items.isEmpty)
}
await checkFavorites()
print("PASS local favorites, removal, empty state, fallback title and persistence")
"""#
let temp = FileManager.default.temporaryDirectory.appendingPathComponent("eto-address-\(UUID().uuidString).swift")
try script.write(to: temp, atomically: true, encoding: .utf8)
defer { try? FileManager.default.removeItem(at: temp) }
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
task.arguments = [temp.path]
try task.run()
task.waitUntilExit()
exit(task.terminationStatus)
