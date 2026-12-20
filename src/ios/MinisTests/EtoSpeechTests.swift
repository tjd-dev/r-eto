import XCTest
@testable import Minis

@available(iOS 18, *)
final class EtoSpeechTests: XCTestCase {
    private func wav(rate: UInt32 = 16_000, samples: [Int16]) -> Data {
        var data = Data("RIFF".utf8)
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        let size = UInt32(samples.count * 2)
        append(36 + size)
        data.append(contentsOf: "WAVEfmt ".utf8)
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(1))
        append(rate)
        append(rate * 2)
        append(UInt16(2))
        append(UInt16(16))
        data.append(contentsOf: "data".utf8)
        append(size)
        for sample in samples { append(sample) }
        return data
    }

    func testPCMIsSignedAndNormalized() throws {
        let clip = wav(samples: [.min, 0, 16384, .max])
        XCTAssertEqual(try EtoSpeechEngine.samples(from: clip), [-1, 0, 0.5, 32767.0 / 32768.0])
    }

    func testMicrophoneRoutesPreserveDuration() throws {
        for rate: UInt32 in [8_000, 16_000, 24_000, 44_100, 48_000] {
            let clip = wav(rate: rate, samples: Array(repeating: 1024, count: Int(rate)))
            let result = try EtoSpeechEngine.samples(from: clip)
            XCTAssertEqual(result.count, 16_000, accuracy: 64)
            XCTAssertEqual(result[result.count / 2], 0.03125, accuracy: 0.001)
        }
    }

    func testInvalidAndTruncatedClipsAreRejected() {
        let valid = wav(samples: [1, 2, 3])
        var stereo = valid
        stereo[22] = 2
        for clip in [Data(), wav(samples: []), wav(rate: 0, samples: [1]), stereo,
                     Data(valid.dropLast()), Data(valid.dropLast(2))] {
            XCTAssertThrowsError(try EtoSpeechEngine.samples(from: clip))
        }
    }

    func testMissingModelsNeverInitiateDownload() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let engine = EtoSpeechEngine(root: directory)
        XCTAssertFalse(engine.installed)
        do {
            _ = try await engine.transcribe(wav(samples: [0]))
            XCTFail("Recognition should fail without installed files")
        } catch EtoSpeechEngine.Failure.missing { }
        do {
            _ = try await engine.speak("Hello", voice: "alba")
            XCTFail("Playback should fail without installed files")
        } catch EtoSpeechEngine.Failure.missing { }
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    // Optional integration run with an already downloaded pack. Never fetch
    // weights or use the microphone in the default test suite.
    func testOfflineSpeechRoundTrip() async throws {
        guard let path = ProcessInfo.processInfo.environment["ETO_SPEECH_TEST_MODELS"] else {
            throw XCTSkip("Set ETO_SPEECH_TEST_MODELS to a local English model directory.")
        }
        let engine = EtoSpeechEngine(root: URL(fileURLWithPath: path))
        XCTAssertTrue(engine.installed)
        let clip = try await engine.speak("Turn on the kitchen lights.", voice: "alba")
        await engine.unload()
        let text = try await engine.transcribe(clip)
        XCTAssertTrue(text.lowercased().contains("kitchen lights"), text)
    }

    @MainActor
    func testLocalSelectionBypassesAllProviderGroupsIndependently() {
        let selection = VoiceSelectionStore.shared
        let original = (selection.inputEntryId, selection.outputEntryId)
        defer { (selection.inputEntryId, selection.outputEntryId) = original }
        selection.inputEntryId = EtoVoiceProvider.inputID
        selection.outputEntryId = EtoVoiceProvider.outputID
        XCTAssertTrue(VoiceProviderResolver.inputProvider() is EtoVoiceProvider)
        XCTAssertTrue(VoiceProviderResolver.outputProvider() is EtoVoiceProvider)
        XCTAssertTrue(VoiceProviderResolver.resolvedInputCandidates().isEmpty)
        XCTAssertTrue(VoiceProviderResolver.resolvedOutputCandidates().isEmpty)
        XCTAssertNil(VoiceProviderResolver.resolvedInputEntry())
        XCTAssertNil(VoiceProviderResolver.resolvedOutputEntry())
        selection.inputEntryId = VoiceProviderResolver.systemEntryId
        XCTAssertTrue(VoiceProviderResolver.inputProvider() is SystemVoiceProvider)
        XCTAssertTrue(VoiceProviderResolver.outputProvider() is EtoVoiceProvider)
        selection.outputEntryId = VoiceProviderResolver.systemEntryId
        XCTAssertTrue(VoiceProviderResolver.outputProvider() is SystemVoiceProvider)
    }
}
