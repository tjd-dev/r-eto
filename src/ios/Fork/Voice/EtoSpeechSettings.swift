import AVFoundation
import SwiftUI

@available(iOS 18, *)
@MainActor
final class EtoSpeechDownload: ObservableObject {
    static let shared = EtoSpeechDownload()
    @Published private(set) var installed = EtoSpeechEngine.shared.installed
    @Published private(set) var progress: Double?
    @Published private(set) var error: String?
    private var task: Task<Void, Never>?
    private var attempt = UUID()

    func install() {
        guard task == nil else { return }
        error = nil
        progress = 0
        let id = UUID()
        attempt = id
        task = Task {
            defer { task = nil; progress = nil }
            do {
                try await EtoSpeechEngine.shared.install { fraction in
                    Task { @MainActor in
                        guard self.attempt == id, let current = self.progress else { return }
                        self.progress = max(current, fraction)
                    }
                }
                installed = true
                VoiceSelectionStore.shared.localInput = true
                if EtoSpeaking.enabled { VoiceSelectionStore.shared.localOutput = true }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
                // Remove incomplete weights so a retry can repair a corrupt pack.
                try? await EtoSpeechEngine.shared.remove()
            }
        }
    }

    func cancel() { task?.cancel() }

    func remove() {
        guard task == nil else { return }
        task = Task {
            defer { task = nil }
            do {
                try await EtoSpeechEngine.shared.remove()
                let selection = VoiceSelectionStore.shared
                if selection.localInput { selection.localInput = false }
                if selection.localOutput { selection.localOutput = false }
                installed = false
                error = nil
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

@available(iOS 18, *)
struct EtoSpeechSettings: View {
    @ObservedObject private var download = EtoSpeechDownload.shared
    @ObservedObject private var selection = VoiceSelectionStore.shared
    @ObservedObject private var output = VoiceOutputState.shared
    @ObservedObject private var mode = VoiceModePreference.shared
    @AppStorage(EtoWalkie.replySpeechKey) private var walkieReplies = EtoWalkie.defaultSpeakReplies
    @AppStorage(EtoVoiceProvider.voiceKey) private var voice = "alba"
    @State private var confirmRemoval = false
    @State private var preview: Task<Void, Never>?
    @State private var previewError: String?

    var body: some View {
        Form {
            Section {
                if download.installed {
                    Toggle("Transcribe on Device", isOn: $selection.localInput)
                        .disabled(mode.isCapturing)
                    if EtoSpeaking.enabled { Toggle("Speak on Device", isOn: $selection.localOutput) }
                } else if let progress = download.progress {
                    ProgressView(value: progress) {
                        Text(progress >= 0.98 ? "Preparing voice…" : "Downloading English…")
                    }
                    Button("Cancel", role: .cancel) { download.cancel() }
                } else {
                    Button {
                        download.install()
                    } label: {
                        Label(download.error == nil ? "Download & Use English" : "Try Again",
                              systemImage: "arrow.down.circle")
                    }
                }
                if let error = download.error {
                    Text(error).font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text("English · On Device")
            } footer: {
                if !EtoSpeaking.enabled {
                    Text(download.installed ? "Turn off on-device dictation to use your configured provider, which may process audio online." : "Download English for offline dictation. Messages you send still go to your chat model.")
                } else if download.installed {
                    Text("Parakeet transcribes your speech. Pocket TTS reads replies. Turn either off to use your configured provider, which may process audio or text online.")
                } else {
                    Text("One download of about 395 MB enables English dictation and speech. Both work offline. Messages you send still go to your chat model.")
                }
            }

            if EtoSpeaking.enabled && download.installed {
                Section {
                    Picker("Voice", selection: $voice) {
                        ForEach(EtoVoiceProvider.presets, id: \.self) { name in
                            Text(name.capitalized).tag(name)
                        }
                    }
                    .onChange(of: voice) {
                        stopPreview()
                        VoiceOutputPlayer.shared.resetActiveModel()
                    }
                    Button {
                        if preview == nil { playPreview() } else { stopPreview() }
                    } label: {
                        Label(preview == nil ? "Preview Voice" : "Stop Preview",
                              systemImage: preview == nil ? "play.fill" : "stop.fill")
                    }
                    .disabled(mode.isCapturing || output.isReadingAloud)
                    if let previewError {
                        Text(previewError).font(.footnote).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Eto’s Voice")
                } footer: {
                    Text("Messages you send still go to your chat model.")
                }
            }

            if EtoSpeaking.enabled {
                Section {
                    Toggle("Speak Walkie-Talkie Replies", isOn: $walkieReplies)
                        .onChange(of: walkieReplies) { _, enabled in
                            if enabled { output.isMuted = false }
                            else { output.stop() }
                        }
                } footer: {
                    Text("Open Walkie-Talkie at the top of a chat, then hold the microphone to talk. Typed messages and regular dictation stay silent.")
                }
            }

            if download.installed {
                Button("Remove Download", role: .destructive) {
                    confirmRemoval = true
                }
                .disabled(mode.isCapturing)
                .confirmationDialog("Remove the English voice and dictation models?", isPresented: $confirmRemoval,
                                    titleVisibility: .visible) {
                    Button("Remove Download", role: .destructive) {
                        stopPreview()
                        if selection.localOutput { VoiceOutputPlayer.shared.stopAll() }
                        download.remove()
                    }
                } message: {
                    Text("Eto will use your configured providers again. They may process audio or text online.")
                }
            }
        }
        .navigationTitle(EtoSpeaking.enabled ? "Voice & Speech" : "Dictation")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { stopPreview() }
        .onChange(of: output.isReadingAloud) { if output.isReadingAloud { stopPreview() } }
        .onChange(of: mode.isCapturing) { if mode.isCapturing { stopPreview() } }
    }

    private func stopPreview() {
        preview?.cancel()
        preview = nil
        previewError = nil
    }

    private func playPreview() {
        previewError = nil
        let name = voice
        preview = Task { @MainActor in
            defer { if !Task.isCancelled { preview = nil } }
            do {
                let audio = try await EtoSpeechEngine.shared.speak(
                    "Good morning. Would you like me to walk you through your day?", voice: name)
                try Task.checkCancellation()
                let player = try AVAudioPlayer(data: audio)
                AudioSessionCoordinator.shared.begin(.replyTTS)
                defer {
                    player.stop()
                    if !output.isReadingAloud && !VoiceOutputPlayer.shared.hasPendingAudio {
                        AudioSessionCoordinator.shared.end(.replyTTS)
                    }
                }
                guard player.play() else { throw EtoSpeechEngine.Failure.emptySpeech }
                while player.isPlaying { try await Task.sleep(for: .milliseconds(100)) }
            } catch {
                if !Task.isCancelled { previewError = error.localizedDescription }
            }
        }
    }
}

/// Shared by Settings and both voice pickers.
@available(iOS 18, *)
struct EtoSpeechLink: View {
    @ObservedObject private var selection = VoiceSelectionStore.shared
    @ObservedObject private var download = EtoSpeechDownload.shared
    @AppStorage(EtoVoiceProvider.voiceKey) private var voice = "alba"
    var direction: VoiceDirection? = nil

    var body: some View {
        NavigationLink {
            EtoSpeechSettings()
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(EtoSpeaking.enabled ? "Voice & Speech" : "Dictation")
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "waveform")
            }
        }
    }

    private var subtitle: String {
        if download.progress != nil { return "Downloading English…" }
        guard download.installed else { return "Download English for offline use" }
        if direction != .output && selection.localInput {
            if !EtoSpeaking.enabled || direction == .input || !selection.localOutput { return "Parakeet · On Device" }
            return "Parakeet & " + voice.capitalized + " · On Device"
        }
        if EtoSpeaking.enabled && direction != .input && selection.localOutput { return voice.capitalized + " · On Device" }
        return "English available on device"
    }
}
