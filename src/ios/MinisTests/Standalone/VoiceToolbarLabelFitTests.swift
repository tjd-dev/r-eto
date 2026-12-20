// The old localized read-replies capsule no longer competes with the
// microphone and send button in the composer. Run with swift on macOS.
import Foundation

/// The chat page's sources, read as one text: AIChatView.swift (state and
/// `body`) first, then every other file under Views/Chat/AIChatView/ - the
/// old single AIChatView.swift was split into them.
func chatViewSource() -> String {
    let ios = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let dir = ios.appendingPathComponent("Views/Chat/AIChatView")
    let main = dir.appendingPathComponent("AIChatView.swift")
    let rest = (FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? [])
        .filter { $0.pathExtension == "swift" && $0.lastPathComponent != "AIChatView.swift" }
        .sorted { $0.path < $1.path }
    return ([main] + rest).compactMap { try? String(contentsOf: $0, encoding: .utf8) }.joined(separator: "\n")
}

var failures = 0
func check(_ label: String, _ actual: Bool, _ expected: Bool = true) {
    if actual == expected { print("  ✅ \(label)") }
    else { print("  ❌ \(label) — expected \(expected), got \(actual)"); failures += 1 }
}

let src = chatViewSource()
check("composer sources available", !src.isEmpty)
check("no read replies capsule in dictation", !src.contains("readAloudToolbarToggle"))
check("no global speech toggle in either chat menu", !src.contains("Speak Responses"))
check("voice controls remain available", src.contains("micButtonContainer") && src.contains("sendButton"))
check("walkie sends and queued messages both carry the spoken reply choice",
      src.contains("vm.send(overrideText: text, speech: EtoWalkie.replySpeech)")
      && src.contains("vm.enqueuePrompt(overrideText: text, fromWalkie: true)"))
check("row width observation remains", src.contains("inputBottomRowWidth = w"))
exit(failures == 0 ? 0 : 1)
