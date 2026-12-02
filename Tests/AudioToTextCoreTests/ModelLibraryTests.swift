import Foundation
import Testing

@testable import AudioToTextCore

struct ModelLibraryTests {
    @Test func recognizesGGMLMagic() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let model = dir.appendingPathComponent("ggml-test.bin")
        try Data([0x6c, 0x6d, 0x67, 0x67, 0x01, 0x02]).write(to: model)
        #expect(ModelLibrary.isModelFile(model))

        let html = dir.appendingPathComponent("error.bin")
        try Data("<!DOCTYPE html>".utf8).write(to: html)
        #expect(!ModelLibrary.isModelFile(html))

        let tiny = dir.appendingPathComponent("tiny.bin")
        try Data([0x6c]).write(to: tiny)
        #expect(!ModelLibrary.isModelFile(tiny))
    }

    @Test func displayNameUsesFriendlyNames() {
        let turbo = URL(fileURLWithPath: "/m/ggml-large-v3-turbo-q5_0.bin")
        #expect(ModelLibrary.displayName(for: turbo) == "Large v3 Turbo")
        #expect(ModelLibrary.displayName(for: URL(fileURLWithPath: "/m/custom.bin")) == "custom")
    }

    @Test func resolvesExistingPaths() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).bin")
        try Data([0x6c, 0x6d, 0x67, 0x67]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        #expect(ModelLibrary.resolve(file.path) == file)
        #expect(ModelLibrary.resolve("no-such-model-\(UUID().uuidString)") == nil)
    }
}
