import Foundation

struct EtoVoiceProvider: VoiceInputCapable, VoiceOutputCapable {
    static let inputID = "eto.local.parakeet"
    static let outputID = "eto.local.pocket"
    static let presets = ["alba", "anna", "charles", "george", "michael", "vera"]
    static let voiceKey = "eto.speech.voice"
    static var voice: String {
        let name = UserDefaults.standard.string(forKey: voiceKey) ?? ""
        return presets.contains(name) ? name : "alba"
    }

    let supportsVoiceInput = true
    let supportsVoiceOutput = true

    func transcribe(_ request: VoiceInputRequest) async throws -> VoiceInputResponse {
        guard #available(iOS 18, *) else { throw VoiceProviderError.unsupported("Requires iOS 18") }
        let text = try await EtoSpeechEngine.shared.transcribe(request.audioData)
        return VoiceInputResponse(text: text, language: "en", duration: nil)
    }

    func synthesize(_ request: VoiceOutputRequest) async throws -> Data {
        guard #available(iOS 18, *) else { throw VoiceProviderError.unsupported("Requires iOS 18") }
        return try await EtoSpeechEngine.shared.speak(request.input, voice: request.voice ?? Self.voice)
    }
}
