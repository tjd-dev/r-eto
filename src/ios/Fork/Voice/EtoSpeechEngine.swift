import CoreML
import FluidAudio
import Foundation

/// Only install() may access the model hub. Inference strictly opens local
/// files, including after a relaunch, a failed load or a missing download.
@available(iOS 18, macOS 15, *)
actor EtoSpeechEngine {
    static let shared = EtoSpeechEngine(root: URL.applicationSupportDirectory
        .appendingPathComponent("EtoSpeech", isDirectory: true))

    private let root: URL
    private let recognition: URL
    private let synthesis: URL
    private let ready: URL
    private var recognizer: AsrManager?
    private var speaker: PocketTtsSmallManager?
    private var idleRelease: Task<Void, Never>?
    private var speakerWarmup: Task<Void, Never>?

    /// Overlap cold local model loads with the user's utterance. This never
    /// downloads a model or starts recording, recognition or playback.
    func warmForWalkie(input: Bool, output: Bool) {
        guard installed, input || output else { return }
        if input { _ = try? loadRecognizer() }
        if output, speaker == nil, speakerWarmup == nil {
            speakerWarmup = Task {
                _ = try? await loadSpeaker()
                if !Task.isCancelled { speakerWarmup = nil }
            }
        }
        releaseAfterIdle()
    }

    init(root: URL) {
        self.root = root
        recognition = root.appendingPathComponent(Repo.parakeetTdtCtc110m.folderName)
        synthesis = root.appendingPathComponent(PocketTtsConstants.defaultModelsSubdirectory)
            .appendingPathComponent(Repo.pocketTts.folderName)
            .appendingPathComponent(PocketTtsSmallModel.english18m.repoSubdirectory)
        ready = root.appendingPathComponent("english-v1.ready")
    }

    nonisolated var installed: Bool {
        [ready, recognition, synthesis].allSatisfy { FileManager.default.fileExists(atPath: $0.path) }
    }

    enum Failure: LocalizedError {
        case missing, invalidAudio, emptySpeech
        var errorDescription: String? {
            switch self {
            case .missing: return "Download the English voice in Settings → Voice & Speech."
            case .invalidAudio: return "R. Eto couldn’t read this recording."
            case .emptySpeech: return "R. Eto couldn’t generate audio for this text."
            }
        }
    }

    func install(progress: @escaping @Sendable (Double) -> Void) async throws {
        let files = FileManager.default
        var directory = root
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        _ = try await AsrModels.download(to: recognition, version: .tdtCtc110m) {
            progress(0.57 * $0.fractionCompleted)
        }
        try Task.checkCancellation()
        _ = try await PocketTtsSmallDownloader.ensurePack(.english18m, directory: root) {
            progress(0.57 + 0.41 * $0.fractionCompleted)
        }
        try Task.checkCancellation()
        // The downloader can leave partial directories. Publish the install
        // only once both models actually open on this device.
        defer { releaseAfterIdle() }
        _ = try loadRecognizer()
        _ = try await loadSpeaker()
        try Task.checkCancellation()
        try Data().write(to: ready, options: .atomic)
    }

    // Keep the models warm for follow-ups without holding hundreds of MB
    // for the rest of the app session.
    private func releaseAfterIdle() {
        idleRelease?.cancel()
        idleRelease = Task { [weak self] in
            try? await Task.sleep(for: .seconds(120))
            guard !Task.isCancelled else { return }
            await self?.unload()
        }
    }

    func unload() {
        speakerWarmup?.cancel()
        speakerWarmup = nil
        idleRelease?.cancel()
        idleRelease = nil
        speaker = nil
        recognizer = nil
    }

    func remove() throws {
        unload()
        if FileManager.default.fileExists(atPath: root.path) {
            try FileManager.default.removeItem(at: root)
        }
    }

    private func loadRecognizer() throws -> AsrManager {
        if let recognizer { return recognizer }
        // The fused 110M encoder can emit only blanks on the Neural Engine.
        let config = MLModelConfiguration()
        config.computeUnits = .cpuOnly
        let models = try AsrModels.loadLocal(from: recognition, version: .tdtCtc110m, configuration: config)
        let manager = AsrManager(models: models)
        recognizer = manager
        return manager
    }

    private func loadSpeaker() async throws -> PocketTtsSmallManager {
        if let speaker { return speaker }
        let manager = PocketTtsSmallManager(model: .english18m)
        try await manager.load(from: synthesis)
        try Task.checkCancellation()
        speaker = manager
        return manager
    }

    /// VoiceActivityDetector and the walkie merger emit canonical mono,
    /// signed little-endian PCM. Keep recordings in memory.
    static func samples(from wav: Data) throws -> [Float] {
        try wav.withUnsafeBytes { bytes in
            func uint16(_ offset: Int) -> UInt16 {
                UInt16(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
            }
            func uint32(_ offset: Int) -> UInt32 {
                UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
            }
            guard bytes.count > 44, bytes.count.isMultiple(of: 2),
                  uint32(0) == 0x46464952, uint32(8) == 0x45564157, // RIFF, WAVE
                  uint32(12) == 0x20746d66, uint32(16) == 16, // fmt
                  uint16(20) == 1, uint16(22) == 1, (8_000...192_000).contains(uint32(24)), uint16(34) == 16,
                  uint32(36) == 0x61746164, Int(uint32(40)) == bytes.count - 44 else {
                throw Failure.invalidAudio
            }
            let samples = stride(from: 44, to: bytes.count, by: 2).map {
                Float(Int16(bitPattern: uint16($0))) / 32768
            }
            // Capture follows the active hardware route, often 48 kHz.
            return try AudioConverter(sampleRate: 16_000)
                .resample(samples, from: Double(uint32(24)))
        }
    }

    func transcribe(_ wav: Data) async throws -> String {
        try Task.checkCancellation()
        guard installed else { throw Failure.missing }
        let samples = try Self.samples(from: wav)
        defer { releaseAfterIdle() }
        let manager = try loadRecognizer()
        var state = TdtDecoderState.make(decoderLayers: AsrModelVersion.tdtCtc110m.decoderLayers)
        let result = try await manager.transcribe(samples, decoderState: &state)
        try Task.checkCancellation()
        return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func speak(_ text: String, voice: String) async throws -> Data {
        try Task.checkCancellation()
        guard installed else { throw Failure.missing }
        defer { releaseAfterIdle() }
        await speakerWarmup?.value
        try Task.checkCancellation()
        let manager = try await loadSpeaker()
        let wav = try await manager.synthesize(text: text, voice: voice)
        try Task.checkCancellation()
        guard wav.count > 44 else { throw Failure.emptySpeech }
        return wav
    }
}
