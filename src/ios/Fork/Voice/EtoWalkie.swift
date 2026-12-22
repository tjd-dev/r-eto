import SwiftUI
import Speech

/// Require a sustained vertical pull from rest at the start of the transcript.
/// Never arm again during a pull that reversed direction or was cancelled.
struct EtoWalkiePull {
    enum Step { case tracking, hint, hold, cancel }
    private var armed = false
    private var furthest: CGFloat = 0

    static func canBegin(offset: CGFloat, inset: CGFloat, decelerating: Bool) -> Bool {
        !decelerating && abs(offset + inset) <= 1
    }

    mutating func move(_ translation: CGPoint) -> Step {
        let y = translation.y
        furthest = max(furthest, y)
        guard abs(translation.x) < 80, furthest - y < 56 else { return .cancel }
        if armed { return .tracking }
        if y >= 100 {
            armed = true
            return .hold
        }
        return y >= 36 ? .hint : .tracking
    }
}

/// Only the glow subscribes to audio updates. Publishing meter samples on
/// the walkie itself would redraw the controls and timer on every mic buffer.
@MainActor
final class EtoWalkieMeter: ObservableObject {
    // Six tenths of a second, independent of the hardware rate and tap size.
    static let count = 60
    struct Peak: Equatable {
        var high = 0.0
        var low = 0.0
        var magnitude: Double { max(high, -low) }
    }
    @Published private(set) var levels = Array(repeating: Peak(), count: count)
    private var history = Array(repeating: Peak(), count: count)
    private var cursor = 0
    private var extrema = Peak()
    private var frames = 0
    private var lastUpdate = -Double.infinity

    func reset() {
        lastUpdate = -.infinity
        frames = 0
        cursor = 0
        extrema = Peak()
        history = Array(repeating: Peak(), count: Self.count)
        levels = history
    }

    // Gate room noise and compress loud peaks. Keep positive and negative
    // excursions separate so the shape follows the actual voice.
    private static func scale(_ peak: Double) -> Double {
        min(1, log1p(max(0, peak - 0.004) * 24) / log1p(12))
    }

    func receive(_ data: Data, sampleRate: Double, at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard (8000...192000).contains(sampleRate), !data.isEmpty, data.count.isMultiple(of: 4) else { return }
        let window = Int((sampleRate / 100).rounded())
        data.withUnsafeBytes { bytes in
            for sample in bytes.bindMemory(to: Float.self) {
                if sample.isFinite {
                    extrema.high = max(extrema.high, Double(sample))
                    extrema.low = min(extrema.low, Double(sample))
                }
                frames += 1
                if frames >= window {
                    history[cursor] = Peak(high: Self.scale(extrema.high), low: -Self.scale(-extrema.low))
                    cursor = (cursor + 1) % Self.count
                    frames = 0
                    extrema = Peak()
                }
            }
        }
        // Throttle publication only. Even a plosive between frames survives.
        guard now - lastUpdate >= 1.0 / 60 else { return }
        lastUpdate = now
        let next = Array(history[cursor...] + history[..<cursor])
        if next != levels { levels = next }
    }
}

@MainActor
final class EtoWalkie: ObservableObject, @preconcurrency VoiceActivityDelegate {
    static let replySpeechKey = "eto.walkie.spokenReplies"
    static let defaultSpeakReplies = true
    static var replySpeech: TurnSpeechOverride {
        guard EtoSpeaking.enabled else { return .off }
        let enabled = UserDefaults.standard.object(forKey: replySpeechKey) as? Bool ?? defaultSpeakReplies
        return enabled ? .on : .off
    }

    enum Phase: Equatable {
        case idle, pulling, holding, pressing, recording(Date), transcribing
    }
    @Published private(set) var phase: Phase = .idle
    let meter = EtoWalkieMeter()
    // A slide to cancel belongs to the mic until the finger lifts, even
    // after capture has stopped. Suppress the composer's keyboard swipe.
    var micTouchActive = false
    var listening: Bool {
        if case .recording = phase { return true }
        return false
    }

    private var timer: Task<Void, Never>?
    private var detector: VoiceActivityDetector?
    private var segments: [Data] = []
    private var recognition: VoiceInputViewModel?

    func pull(_ step: EtoWalkiePull.Step, actions: ComposerActionChannel) {
        guard EtoSpeaking.enabled else { return }
        switch step {
        case .tracking: break
        case .hint: if phase == .idle { phase = .pulling }
        case .hold:
            guard phase == .idle || phase == .pulling else { return }
            arm(.holding, actions: actions)
        case .cancel: cancel()
        }
    }

    // A short press still opens dictation. No tap is emitted if permission,
    // interruption, sliding away or leaving the chat cancelled a longer hold.
    func beginPress(_ actions: ComposerActionChannel, alreadyHeld: Bool = false) -> Bool {
        guard EtoSpeaking.enabled, phase == .idle, !VoiceModePreference.shared.isCapturing,
              actions.send(.walkieAvailable) else { return false }
        if alreadyHeld { start(actions) }
        else { arm(.pressing, actions: actions) }
        return true
    }

    func endPress(_ actions: ComposerActionChannel) -> Bool {
        if phase == .pressing {
            cancel()
            return true
        }
        if listening { release(actions) }
        return false
    }

    private func arm(_ pending: Phase, actions: ComposerActionChannel) {
        phase = pending
        timer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: pending == .pressing ? 160_000_000 : 300_000_000)
            guard !Task.isCancelled, let self, self.phase == pending else { return }
            self.start(actions)
        }
    }

    private func start(_ actions: ComposerActionChannel) {
        guard actions.send(.walkieAvailable), !VoiceModePreference.shared.isCapturing else {
            cancel()
            return
        }
        // Permission alerts break the continuous touch. Never open the mic on
        // return from an alert, even if UIKit hasn't delivered cancellation yet.
        let system = VoiceProviderResolver.inputProvider() is SystemVoiceProvider
        guard VoiceActivityDetector.microphonePermission == .granted,
              !system || SystemVoiceProvider.speechAuthStatus == .authorized else {
            cancel()
            Task {
                if !(await VoiceActivityDetector.requestMicrophonePermission()) {
                    Self.report(.micPermissionDenied)
                } else if system, !(await SystemVoiceProvider.ensureSpeechAuthorization()) {
                    Self.report(.speechPermissionDenied)
                } else {
                    MinisToast.show(AppLocalized("Hold again to talk"), systemImage: "mic")
                }
            }
            return
        }
        let detector = VoiceActivityDetector()
        detector.delegate = self
        VoiceOutputPlayer.shared.stopAll()
        #if os(iOS) && !targetEnvironment(macCatalyst)
        AudioSessionCoordinator.shared.walkieCapture = true
        #endif
        do {
            try detector.start()
        } catch {
            #if os(iOS) && !targetEnvironment(macCatalyst)
            AudioSessionCoordinator.shared.walkieCapture = false
            #endif
            cancel()
            Self.report(.startFailed(error.localizedDescription))
            return
        }
        // Snapshot recognition before recording, while the chosen provider
        // still matches the permission check above.
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let model = VoiceInputViewModel()
        model.prepare()
        recognition = model
        self.detector = detector
        VoiceModePreference.shared.isCapturing = true
        actions.send(.releaseFocus)
        phase = .recording(Date())
        if #available(iOS 18, macOS 15, *) {
            let input = VoiceSelectionStore.shared.localInput
            let output = VoiceSelectionStore.shared.localOutput && Self.replySpeech == .on
            if input || output {
                Task { await EtoSpeechEngine.shared.warmForWalkie(input: input, output: output) }
            }
        }
        // Keep the merged clip within the system recognizer's one-minute limit.
        timer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 55_000_000_000)
            guard !Task.isCancelled, let self else { return }
            self.cancel()
            MinisToast.show(AppLocalized("Recording cancelled. Hold for less than 55 seconds."), systemImage: "mic.slash")
        }
    }

    func microphoneDidUpdate(pcmData: Data, sampleRate: Double) {
        guard listening else { return }
        meter.receive(pcmData, sampleRate: sampleRate)
    }

    func voiceActivityDidEnd(audioData: Data, reason: SegmentEndReason) {
        // Keep pauses within a single push-to-talk message. No provider gets
        // the audio until the user releases their finger to send.
        if detector != nil { segments.append(audioData) }
    }

    func voiceActivityInterrupted() {
        cancel()
        MinisToast.show(AppLocalized("Recording interrupted"), systemImage: "mic.slash")
    }

    func release(_ actions: ComposerActionChannel) {
        guard case .recording = phase, let detector, detector.isCapturing else {
            cancel()
            return
        }
        timer?.cancel()
        phase = .transcribing
        meter.reset()
        detector.flush()
        detector.stop()
        VoiceModePreference.shared.isCapturing = false
        // flush() enqueues the final segment on the main queue.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.detector === detector else { return }
            self.detector = nil
            guard let wav = VoiceInputViewModel.mergeWavSegments(self.segments) else {
                self.cancel()
                Self.report(.noSpeechRecognized)
                return
            }
            self.segments.removeAll()
            guard let model = self.recognition else { self.cancel(); return }
            model.voiceActivityDidEnd(audioData: wav, reason: .manualFlush)
            model.finishWalkieClip { [weak self, weak model] ok in
                guard let self, let model, self.recognition === model else { return }
                self.recognition = nil
                self.phase = .idle
                if model.retryPrompt != nil, let failure = model.lastFailure { Self.report(failure) }
                let text = model.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
                if ok, !text.isEmpty { actions.send(.walkieMessage(text)) }
            }
        }
    }

    func cancel() {
        timer?.cancel()
        timer = nil
        if listening { meter.reset() }
        if let detector {
            detector.delegate = nil
            detector.stop()
            if case .recording = phase { VoiceModePreference.shared.isCapturing = false }
            self.detector = nil
        }
        segments.removeAll()
        let model = recognition
        recognition = nil
        model?.cancelTranscription()
        if phase != .idle { phase = .idle }
    }

    private static func report(_ failure: VoiceInputFailure) {
        MinisToast.show(failure.message, duration: 3, systemImage: failure.systemImage)
    }
}
