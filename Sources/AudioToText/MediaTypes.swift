import AudioToTextCore
import UniformTypeIdentifiers

enum MediaTypes {
    /// Everything the decoder accepts. Extensions without a registered system
    /// type (mkv, webm…) still resolve to dynamic types the open panel honors.
    static let openPanelTypes: [UTType] = {
        var types: [UTType] = [.audio, .movie, .audiovisualContent]
        for ext in AudioDecoder.allExtensions {
            if let type = UTType(filenameExtension: ext), !types.contains(type) {
                types.append(type)
            }
        }
        return types
    }()

    static let modelType = UTType(filenameExtension: "bin") ?? .data

    static func contentType(for format: TranscriptFormat) -> UTType {
        switch format {
        case .text: .plainText
        case .srt: UTType(filenameExtension: "srt") ?? .plainText
        case .vtt: UTType(filenameExtension: "vtt") ?? .plainText
        }
    }

    static func isSupported(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if AudioDecoder.allExtensions.contains(ext) { return true }
        guard let type = UTType(filenameExtension: ext) else { return false }
        return type.conforms(to: .audiovisualContent)
    }

    static func isVideo(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension.lowercased()) else { return false }
        return type.conforms(to: .movie) || ["mkv", "webm", "avi", "wmv", "flv", "ogv"].contains(url.pathExtension)
    }
}
