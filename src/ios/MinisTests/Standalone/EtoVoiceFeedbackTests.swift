// Exercise the production handoff with a chat that accepts or rejects a turn.
// The success haptic means accepted or queued, never mere finger release.
import Foundation
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
let model = try String(contentsOf: root.appendingPathComponent("Agent/Chat/AIChatViewModel+ProgrammaticPrompt.swift"), encoding: .utf8)
let view = try String(contentsOf: root.appendingPathComponent("Views/Chat/AIChatView/AIChatView+InputBar.swift"), encoding: .utf8)
let send = model[model.range(of: "func sendWalkieMessage")!.lowerBound..<model.range(of: "/// Add the instruction to the outbound copy")!.lowerBound]
let handoff = view[view.range(of: "case .walkieMessage(let text):")!.upperBound..<view.range(of: "case .send: performSend()")!.lowerBound]
let code = """
import Foundation
@MainActor enum EtoSpeaking { static var enabled = false }
enum EtoWalkie { static let replySpeech = true }
@MainActor enum Haptics {
    enum Outcome { case success }
    static var count = 0
    static func notify(_ result: Outcome) { count += 1 }
}
@MainActor final class VoiceModePreference {
    static let shared = VoiceModePreference()
    var isCapturing = false
}
struct Scroll { func send() {} }
@MainActor final class Chat {
    let forceScrollToBottom = Scroll()
    var isProcessing = false
    var turnFromWalkie = false
    var accept = false
    var promptQueue: [String] = []
    func send(overrideText: String, speech: Bool) { isProcessing = accept }
    func enqueuePrompt(overrideText: String, fromWalkie: Bool) {
        if accept { promptQueue.append(overrideText) }
    }
    \(send)
}
let vm = Chat()
@MainActor func deliver(_ text: String, etoCanTalk: Bool = true) -> Bool {
    \(handoff)
}
vm.accept = true
precondition(!deliver("disabled") && !vm.isProcessing && Haptics.count == 0)
vm.isProcessing = true
precondition(!deliver("disabled queue") && vm.promptQueue.isEmpty && Haptics.count == 0)
vm.isProcessing = false
vm.accept = false
EtoSpeaking.enabled = true
precondition(!deliver("rejected") && !vm.turnFromWalkie && Haptics.count == 0)
vm.accept = true
VoiceModePreference.shared.isCapturing = true
precondition(!deliver("recording") && Haptics.count == 0)
VoiceModePreference.shared.isCapturing = false
precondition(!deliver("locked", etoCanTalk: false) && Haptics.count == 0)
precondition(deliver("start") && vm.isProcessing && Haptics.count == 1)
precondition(deliver("next") && vm.promptQueue == ["next"] && Haptics.count == 2)
vm.accept = false
precondition(!deliver("full") && Haptics.count == 2)
print("PASS one success cue per accepted turn or queue insertion, none for blocked or rejected messages")
"""
let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("feedback-\(UUID()).swift")
try code.write(to: tmp, atomically: true, encoding: .utf8)
defer { try? FileManager.default.removeItem(at: tmp) }
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
process.arguments = ["-swift-version", "6", tmp.path]
try process.run()
process.waitUntilExit()
exit(process.terminationStatus)
