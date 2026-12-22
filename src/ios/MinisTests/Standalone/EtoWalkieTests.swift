#!/usr/bin/env swift
// Run the real pull and recording state machine without a microphone or a provider.
import Foundation

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
let source = try String(contentsOf: root.appendingPathComponent("Fork/Voice/EtoWalkie.swift"), encoding: .utf8)
let test = source + #"""

@MainActor enum EtoSpeaking { static var enabled = false }
enum TurnSpeechOverride { case on, off }
struct VoiceSelectionStore {
    static let shared = VoiceSelectionStore()
    let localInput = false, localOutput = false
}
actor EtoSpeechEngine {
    static let shared = EtoSpeechEngine()
    func warmForWalkie(input: Bool, output: Bool) {}
}
final class WalkiePreferences {
    static let standard = WalkiePreferences()
    var values: [String: Bool] = [:]
    func object(forKey key: String) -> Any? { values[key] }
}
typealias UserDefaults = WalkiePreferences
enum SegmentEndReason { case manualFlush, silenceDetected }
protocol VoiceActivityDelegate: AnyObject {
    func voiceActivityDidEnd(audioData: Data, reason: SegmentEndReason)
    func voiceActivityInterrupted()
}
final class VoiceActivityDetector {
    enum Permission { case granted, denied, undetermined }
    static var microphonePermission = Permission.granted
    static var starts = 0
    static var flushData = Data([2])
    static func requestMicrophonePermission() async -> Bool { microphonePermission != .denied }
    weak var delegate: VoiceActivityDelegate?
    var isCapturing = false
    func start() throws { Self.starts += 1; isCapturing = true }
    func stop() { isCapturing = false }
    func flush() {
        DispatchQueue.main.async {
            self.delegate?.voiceActivityDidEnd(audioData: Self.flushData, reason: .manualFlush)
        }
    }
}
final class VoiceModePreference { static let shared = VoiceModePreference(); var isCapturing = false }
final class VoiceOutputPlayer { static let shared = VoiceOutputPlayer(); func stopAll() {} }
enum VoiceProviderResolver { static func inputProvider() -> Any { SystemVoiceProvider() } }
class SystemVoiceProvider {
    static var speechAuthStatus = SFSpeechRecognizerAuthorizationStatus.authorized
    static func ensureSpeechAuthorization() async -> Bool { speechAuthStatus == .authorized }
}
enum VoiceInputFailure {
    case micPermissionDenied, speechPermissionDenied, noSpeechRecognized, startFailed(String)
    var message: String { String(describing: self) }
    var systemImage: String { "mic" }
}
@MainActor final class VoiceInputViewModel {
    static var submitted: [Data] = []
    static var completion: ((Bool) -> Void)?
    static func mergeWavSegments(_ parts: [Data]) -> Data? {
        let data = parts.reduce(Data(), +)
        return data.isEmpty ? nil : data
    }
    var lastFailure: VoiceInputFailure?
    var retryPrompt: String?
    var transcript = " hello "
    func prepare() {}
    func voiceActivityDidEnd(audioData: Data, reason: SegmentEndReason) { Self.submitted.append(audioData) }
    func finishWalkieClip(completion: @escaping (Bool) -> Void) { Self.completion = completion }
    func cancelTranscription() { Self.completion?(false) }
}
enum MinisToast {
    static var last = ""
    static func show(_ message: String, duration: TimeInterval = 1, systemImage: String) { last = message }
}
func AppLocalized(_ key: String) -> String { key }
@MainActor struct UIImpactFeedbackGenerator {
    static var impacts = 0
    enum Style { case medium }
    let style: Style
    func impactOccurred() { Self.impacts += 1 }
}
final class ComposerActionChannel {
    enum Action { case walkieAvailable, releaseFocus, walkieMessage(String) }
    var available = true
    var messages: [String] = []
    @discardableResult func send(_ action: Action) -> Bool {
        if case .walkieAvailable = action { return available }
        if case let .walkieMessage(message) = action { messages.append(message) }
        return true
    }
}
@MainActor func run() async throws {
    let disabled = EtoWalkie(), blocked = ComposerActionChannel()
    WalkiePreferences.standard.values[EtoWalkie.replySpeechKey] = true
    precondition(EtoWalkie.replySpeech == .off)
    disabled.pull(.hold, actions: blocked)
    precondition(disabled.phase == .idle && !disabled.beginPress(blocked, alreadyHeld: true))
    precondition(VoiceActivityDetector.starts == 0 && blocked.messages.isEmpty)
    print("PASS disabled walkie ignores holds, pulls and saved speech preference")
    WalkiePreferences.standard.values[EtoWalkie.replySpeechKey] = nil
    EtoSpeaking.enabled = true
    precondition(EtoWalkie.replySpeech == .on)
    WalkiePreferences.standard.values[EtoWalkie.replySpeechKey] = false
    precondition(EtoWalkie.replySpeech == .off)
    WalkiePreferences.standard.values[EtoWalkie.replySpeechKey] = true
    precondition(EtoWalkie.replySpeech == .on)
    WalkiePreferences.standard.values[EtoWalkie.replySpeechKey] = nil
    precondition(EtoWalkie.replySpeech == .on)
    print("PASS replies default to spoken and honor preference changes")
    precondition(EtoWalkiePull.canBegin(offset: -44, inset: 44, decelerating: false))
    precondition(!EtoWalkiePull.canBegin(offset: 80, inset: 44, decelerating: false))
    precondition(!EtoWalkiePull.canBegin(offset: 0, inset: 0, decelerating: true))
    var pull = EtoWalkiePull()
    precondition(pull.move(.init(x: 4, y: 30)) == .tracking)
    precondition(pull.move(.init(x: 4, y: 63)) == .hint)
    precondition(pull.move(.init(x: 4, y: 106)) == .hold)
    precondition(pull.move(.init(x: 4, y: 124)) == .tracking)
    precondition(pull.move(.init(x: 4, y: 61)) == .cancel)
    precondition(pull.move(.init(x: 90, y: 140)) == .cancel)
    print("PASS only at rest at the top, one hold, upward and sideways cancellation")

    let walkie = EtoWalkie(), actions = ComposerActionChannel()
    func hold() async throws {
        walkie.pull(.hold, actions: actions)
        try await Task.sleep(nanoseconds: 400_000_000)
    }
    walkie.pull(.hold, actions: actions)
    walkie.release(actions)
    try await Task.sleep(nanoseconds: 400_000_000)
    precondition(VoiceActivityDetector.starts == 0)
    VoiceActivityDetector.microphonePermission = .denied
    try await hold()
    precondition(VoiceActivityDetector.starts == 0 && MinisToast.last == "micPermissionDenied")
    VoiceActivityDetector.microphonePermission = .granted
    SystemVoiceProvider.speechAuthStatus = .denied
    try await hold()
    precondition(VoiceActivityDetector.starts == 0 && MinisToast.last == "speechPermissionDenied")
    SystemVoiceProvider.speechAuthStatus = .authorized
    print("PASS quick flick and permission denials never open the mic")

    try await hold()
    precondition(VoiceModePreference.shared.isCapturing)
    walkie.voiceActivityDidEnd(audioData: Data([1]), reason: .silenceDetected)
    walkie.cancel()
    precondition(!VoiceModePreference.shared.isCapturing && VoiceInputViewModel.submitted.isEmpty)
    try await hold()
    walkie.voiceActivityDidEnd(audioData: Data([1]), reason: .silenceDetected)
    walkie.release(actions)
    try await Task.sleep(nanoseconds: 30_000_000)
    precondition(VoiceInputViewModel.submitted == [Data([1, 2])])
    precondition(!VoiceModePreference.shared.isCapturing && actions.messages.isEmpty)
    let delayed = VoiceInputViewModel.completion
    walkie.cancel()
    delayed?(true)
    precondition(actions.messages.isEmpty)
    print("PASS discard before transcription, merge final flush, cancel while transcribing")

    try await hold()
    walkie.release(actions)
    try await Task.sleep(nanoseconds: 30_000_000)
    VoiceInputViewModel.completion?(true)
    VoiceInputViewModel.completion?(true)
    precondition(actions.messages == ["hello"] && walkie.phase == .idle)
    VoiceActivityDetector.flushData = Data()
    try await hold()
    walkie.release(actions)
    try await Task.sleep(nanoseconds: 30_000_000)
    precondition(actions.messages == ["hello"] && MinisToast.last == "noSpeechRecognized")
    print("PASS exactly one send and no send for silence")

    func pcm(_ amplitude: Float) -> Data {
        Array(repeating: amplitude, count: 480).withUnsafeBytes { Data($0) }
    }
    let meter = EtoWalkieMeter()
    meter.receive(pcm(0.002), sampleRate: 48000, at: 0)
    precondition(meter.levels.allSatisfy { $0.magnitude == 0 })
    meter.receive(pcm(0.01), sampleRate: 48000, at: 0.02)
    let quiet = meter.levels.last!.high
    meter.receive(pcm(1), sampleRate: 48000, at: 0.025)
    precondition(quiet > 0 && meter.levels.last!.high == quiet)
    meter.receive(pcm(-0.3), sampleRate: 48000, at: 0.04)
    precondition(meter.levels.last!.low < -quiet && meter.levels.last!.high == 0)
    precondition(meter.levels.dropLast().last!.high == 1)
    meter.receive(pcm(.nan), sampleRate: 48000, at: 0.06)
    meter.receive(pcm(.infinity), sampleRate: 48000, at: 0.08)
    meter.receive(Data([1]), sampleRate: 48000, at: 0.1)
    meter.receive(pcm(1), sampleRate: .nan, at: 0.12)
    precondition(meter.levels.last!.magnitude == 0)
    precondition(meter.levels.allSatisfy { $0.magnitude.isFinite && $0.magnitude <= 1 })
    for n in 0..<EtoWalkieMeter.count {
        meter.receive(pcm(0), sampleRate: 48000, at: 1 + Double(n) * 0.02)
    }
    precondition(meter.levels.allSatisfy { $0.magnitude == 0 })
    meter.receive(pcm(-0.1), sampleRate: 16000, at: 4)
    precondition(meter.levels.filter { $0.low < 0 }.count == 3)
    meter.reset()
    meter.receive(pcm(0.1).prefix(200), sampleRate: 48000, at: 5)
    meter.receive(pcm(-0.2).dropFirst(200), sampleRate: 48000, at: 5.02)
    precondition(meter.levels.last!.high > 0 && meter.levels.last!.low < 0)
    print("PASS independent PCM peaks, sub-frame transients, silence, sample rates and split buffers")

    let impacts = UIImpactFeedbackGenerator.impacts
    let starts = VoiceActivityDetector.starts
    actions.available = false
    precondition(!walkie.beginPress(actions))
    actions.available = true
    precondition(walkie.beginPress(actions))
    precondition(walkie.endPress(actions))
    try await Task.sleep(nanoseconds: 280_000_000)
    precondition(VoiceActivityDetector.starts == starts && walkie.phase == .idle)
    VoiceActivityDetector.microphonePermission = .denied
    precondition(walkie.beginPress(actions))
    try await Task.sleep(nanoseconds: 280_000_000)
    precondition(!walkie.endPress(actions) && VoiceActivityDetector.starts == starts)
    VoiceActivityDetector.microphonePermission = .granted
    precondition(UIImpactFeedbackGenerator.impacts == impacts)
    print("PASS quick tap keeps dictation, denied holds and unavailable chats never start")

    precondition(walkie.beginPress(actions, alreadyHeld: true))
    precondition(walkie.listening && VoiceModePreference.shared.isCapturing)
    precondition(!walkie.beginPress(actions, alreadyHeld: true))
    precondition(UIImpactFeedbackGenerator.impacts == impacts + 1)
    walkie.cancel()
    precondition(!walkie.endPress(actions) && !VoiceModePreference.shared.isCapturing)
    print("PASS rail hold starts once without a second delay, slide cancellation suppresses tap")

    func press() async throws {
        precondition(walkie.beginPress(actions))
        try await Task.sleep(nanoseconds: 300_000_000)
        precondition(walkie.listening && VoiceModePreference.shared.isCapturing)
        walkie.microphoneDidUpdate(pcmData: pcm(0.15), sampleRate: 48000)
        precondition(walkie.meter.levels.last!.high > 0)
    }
    let before = VoiceInputViewModel.submitted.count
    try await press()
    walkie.cancel()
    precondition(!walkie.endPress(actions))
    precondition(!VoiceModePreference.shared.isCapturing && walkie.meter.levels.allSatisfy { $0.magnitude == 0 })
    try await press()
    walkie.voiceActivityInterrupted()
    precondition(!walkie.endPress(actions) && !VoiceModePreference.shared.isCapturing)
    precondition(VoiceInputViewModel.submitted.count == before)
    print("PASS cancellation and interruption discard the hold and clear the glow")

    VoiceActivityDetector.flushData = Data([4])
    try await press()
    walkie.voiceActivityDidEnd(audioData: Data([3]), reason: .silenceDetected)
    precondition(walkie.listening && VoiceInputViewModel.submitted.count == before)
    precondition(!walkie.endPress(actions))
    precondition(!VoiceModePreference.shared.isCapturing && walkie.phase == .transcribing)
    walkie.microphoneDidUpdate(pcmData: pcm(0.5), sampleRate: 48000)
    precondition(walkie.meter.levels.allSatisfy { $0.magnitude == 0 })
    try await Task.sleep(nanoseconds: 30_000_000)
    precondition(VoiceInputViewModel.submitted.last == Data([3, 4]))
    VoiceInputViewModel.completion?(true)
    precondition(actions.messages == ["hello", "hello"] && walkie.phase == .idle)
    print("PASS press listens through pauses, release stops immediately and sends once")
}
try await run()
"""#
let temp = FileManager.default.temporaryDirectory.appendingPathComponent("eto-walkie-\(UUID().uuidString).swift")
try test.write(to: temp, atomically: true, encoding: .utf8)
defer { try? FileManager.default.removeItem(at: temp) }
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
task.arguments = [temp.path]
try task.run()
task.waitUntilExit()
exit(task.terminationStatus)
