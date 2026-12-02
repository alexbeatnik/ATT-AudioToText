import Foundation

/// A whisper.cpp ggml model file the app can use.
public struct WhisperModel: Identifiable, Hashable, Sendable {
    public let url: URL
    /// Shipped inside the app bundle (read-only, always present).
    public let isBundled: Bool

    public var id: String { url.path }
    public var name: String { ModelLibrary.displayName(for: url) }
}

public enum ModelLibraryError: LocalizedError {
    case notAModel(String)

    public var errorDescription: String? {
        switch self {
        case .notAModel(let name):
            "\(name) is not a whisper.cpp model (ggml .bin file)."
        }
    }
}

/// The app ships with Large v3 Turbo in Contents/Resources/Models, so it
/// works offline from the first launch with nothing to download. Extra models
/// a user adds live in ~/Library/Application Support/AudioToText/Models.
public enum ModelLibrary {
    public static var bundledDirectory: URL? {
        Bundle.main.resourceURL?.appendingPathComponent("Models", isDirectory: true)
    }

    public static var userDirectory: URL {
        let base =
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("AudioToText/Models", isDirectory: true)
    }

    /// Bundled model first, then user-added ones by name.
    public static func availableModels() -> [WhisperModel] {
        let bundled = bundledDirectory.map { modelFiles(in: $0) } ?? []
        let user = modelFiles(in: userDirectory)
        return bundled.map { WhisperModel(url: $0, isBundled: true) }
            + user.map { WhisperModel(url: $0, isBundled: false) }
    }

    /// Finds a model by path or by short name ("large-v3-turbo-q5_0", "base").
    public static func resolve(_ nameOrPath: String) -> URL? {
        let path = (nameOrPath as NSString).expandingTildeInPath
        if FileManager.default.fileExists(atPath: path) { return URL(fileURLWithPath: path) }
        let fileName = nameOrPath.hasSuffix(".bin") ? nameOrPath : "ggml-\(nameOrPath).bin"
        return availableModels().first { $0.url.lastPathComponent == fileName }?.url
    }

    private static let knownNames = [
        "ggml-large-v3-turbo-q5_0.bin": "Large v3 Turbo",
        "ggml-large-v3-turbo-q8_0.bin": "Large v3 Turbo (q8)",
        "ggml-large-v3-turbo.bin": "Large v3 Turbo (full precision)",
        "ggml-large-v3-q5_0.bin": "Large v3",
        "ggml-large-v3.bin": "Large v3 (full precision)",
        "ggml-medium.bin": "Medium",
        "ggml-small.bin": "Small",
        "ggml-base.bin": "Base",
        "ggml-tiny.bin": "Tiny",
    ]

    public static func displayName(for url: URL) -> String {
        knownNames[url.lastPathComponent] ?? url.deletingPathExtension().lastPathComponent
    }

    /// Cheap sanity check: ggml model files start with the "ggml" magic
    /// (0x67676d6c, little-endian). Catches HTML error pages and truncated
    /// files before whisper tries to load them.
    public static func isModelFile(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 4), header.count == 4 else { return false }
        let magic = header.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        return UInt32(littleEndian: magic) == 0x6767_6d6c
    }

    /// Copies a model the user already has into the user library. On APFS
    /// this is a clone, so even multi-GB models are added instantly.
    @discardableResult
    public static func importModel(from source: URL) throws -> URL {
        guard isModelFile(source) else { throw ModelLibraryError.notAModel(source.lastPathComponent) }
        try FileManager.default.createDirectory(at: userDirectory, withIntermediateDirectories: true)
        let destination = userDirectory.appendingPathComponent(source.lastPathComponent)
        if source.standardizedFileURL == destination.standardizedFileURL { return destination }
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.copyItem(at: source, to: destination)
        return destination
    }

    private static func modelFiles(in directory: URL) -> [URL] {
        let files =
            (try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return
            files
            .filter { $0.pathExtension == "bin" && isModelFile($0) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}
