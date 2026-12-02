import Foundation
import Testing

@testable import AudioToTextCore

/// End-to-end check against a real model. Skipped unless a model path is given:
///   AUDIOTOTEXT_TEST_MODEL=~/Library/Application\ Support/AudioToText/Models/ggml-base.bin swift test
struct WhisperEngineTests {
    static let modelPath = ProcessInfo.processInfo.environment["AUDIOTOTEXT_TEST_MODEL"]

    @Test(.enabled(if: modelPath != nil, "set AUDIOTOTEXT_TEST_MODEL to a ggml model"))
    func transcribesSynthesizedSpeech() async throws {
        let audio = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).aiff")
        defer { try? FileManager.default.removeItem(at: audio) }
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-o", audio.path, "The weather today is sunny and warm."]
        try say.run()
        say.waitUntilExit()

        let samples = try await AudioDecoder.decode(url: audio)
        let padding = WhisperEngine.leadingPadding
        let padded = try await AudioDecoder.decode(url: audio, leadingSilence: padding)
        let model = URL(fileURLWithPath: (Self.modelPath! as NSString).expandingTildeInPath)
        let options = TranscriptionOptions(language: "en")
        // Both ways of providing the leading silence must give the same timings.
        let (copied, inPlace) = try {
            let engine = try WhisperEngine(modelURL: model)
            return (
                try engine.transcribe(samples: samples, options: options),
                try engine.transcribe(samples: padded, leadingSilence: padding, options: options)
            )
        }()
        for result in [copied, inPlace] {
            let text = TranscriptFormatter.plainText(result.segments).lowercased()
            #expect(text.contains("weather"))
            #expect(result.language == "en")
            #expect(result.segments.first!.start < 0.5)
        }
        #expect(copied.segments.map(\.start) == inPlace.segments.map(\.start))
    }

    @Test func missingModelFailsClearly() {
        #expect(throws: WhisperError.self) {
            _ = try WhisperEngine(modelURL: URL(fileURLWithPath: "/nonexistent/ggml-none.bin"))
        }
    }
}
