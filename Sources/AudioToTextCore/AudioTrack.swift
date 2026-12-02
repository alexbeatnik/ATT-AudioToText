import Foundation

/// One audio track of a media file. Films often carry several (dubs,
/// voice-overs, the original), and transcribing the wrong one is useless.
public struct AudioTrack: Identifiable, Hashable, Sendable {
    /// Position among the file's audio tracks, 0-based (`-map 0:a:<index>`).
    public let index: Int
    /// ISO 639 code as stored in the file ("ukr", "en"), if any.
    public let language: String?
    public let title: String?
    public let codec: String?
    public let channels: Int?
    public var isDefault: Bool

    public var id: Int { index }

    public init(
        index: Int, language: String? = nil, title: String? = nil, codec: String? = nil, channels: Int? = nil,
        isDefault: Bool = false
    ) {
        self.index = index
        self.language = language
        self.title = title
        self.codec = codec
        self.channels = channels
        self.isDefault = isDefault
    }

    /// e.g. "Ukrainian — Postmodern [дубляж]" or "Track 2 · AC3 stereo".
    public var displayName: String {
        var head = "Track \(index + 1)"
        if let language, let name = Self.languageName(language) {
            head = name
        }
        if let title, !title.isEmpty {
            return "\(head) — \(title)"
        }
        let details = [codec?.uppercased(), channels.map(Self.channelName)].compactMap { $0 }
        return details.isEmpty ? head : "\(head) · \(details.joined(separator: " "))"
    }

    static func languageName(_ code: String) -> String? {
        guard code != "und", !code.isEmpty else { return nil }
        return Locale(identifier: "en").localizedString(forLanguageCode: code) ?? code
    }

    static func channelName(_ count: Int) -> String {
        switch count {
        case 1: "mono"
        case 2: "stereo"
        case 6: "5.1"
        case 8: "7.1"
        default: "\(count) ch"
        }
    }

    /// The whisper language code for this track's language, when whisper
    /// supports it — lets the app follow the track instead of a stale setting.
    public var whisperLanguage: String? {
        guard let language, language != "und" else { return nil }
        let code = Self.bibliographicCodes[language] ?? Locale.Language(identifier: language).languageCode?.identifier
        guard let code, WhisperLanguages.all.contains(where: { $0.code == code }) else { return nil }
        return code
    }

    /// ISO 639-2/B codes, common in Matroska files, that Foundation doesn't map
    /// to the two-letter codes whisper uses.
    private static let bibliographicCodes = [
        "alb": "sq", "arm": "hy", "baq": "eu", "bur": "my", "chi": "zh", "cze": "cs", "dut": "nl",
        "fre": "fr", "geo": "ka", "ger": "de", "gre": "el", "ice": "is", "mac": "mk", "mao": "mi",
        "may": "ms", "per": "fa", "rum": "ro", "slo": "sk", "tib": "bo", "wel": "cy",
    ]

    /// The track to use when the user hasn't picked one: the file's default,
    /// else the first.
    public static func preferred(in tracks: [AudioTrack]) -> AudioTrack? {
        tracks.first(where: \.isDefault) ?? tracks.first
    }
}

/// Reads audio stream info from the banner `ffmpeg -i <file>` prints to
/// stderr — the only probe available without also shipping ffprobe.
enum FFmpegProbeParser {
    static func mediaInfo(from output: String) -> MediaInfo {
        MediaInfo(duration: duration(from: output), audioTracks: audioTracks(from: output))
    }

    // "  Duration: 03:14:54.67, start: 0.000000, bitrate: 2733 kb/s"
    static func duration(from output: String) -> TimeInterval? {
        guard let range = output.range(of: "Duration: ") else { return nil }
        let value = output[range.upperBound...].prefix(while: { $0 != "," && !$0.isNewline })
        let parts = value.split(separator: ":").compactMap { Double($0) }
        guard parts.count == 3 else { return nil }
        return parts[0] * 3600 + parts[1] * 60 + parts[2]
    }

    static func audioTracks(from output: String) -> [AudioTrack] {
        // Only the input's streams; a probe has no output section, but be safe.
        let input = output.components(separatedBy: "\nOutput #").first ?? output
        let lines = input.components(separatedBy: .newlines)
        var tracks: [AudioTrack] = []
        var index = 0
        var i = 0
        while i < lines.count {
            let line = lines[i]
            guard let stream = parseStreamLine(line) else {
                i += 1
                continue
            }
            // Metadata lines follow, indented deeper than the "Stream" line.
            var title: String?
            let indent = line.prefix(while: { $0 == " " }).count
            var j = i + 1
            while j < lines.count {
                let next = lines[j]
                let nextIndent = next.prefix(while: { $0 == " " }).count
                if nextIndent <= indent || next.trimmingCharacters(in: .whitespaces).hasPrefix("Stream #") { break }
                if title == nil, let value = metadataValue(next, key: "title") { title = value }
                j += 1
            }
            tracks.append(
                AudioTrack(
                    index: index, language: stream.language, title: title, codec: stream.codec,
                    channels: stream.channels, isDefault: stream.isDefault))
            index += 1
            i = j
        }
        return tracks
    }

    private struct StreamInfo {
        var language: String?
        var codec: String
        var channels: Int?
        var isDefault: Bool
    }

    // "  Stream #0:1(ukr): Audio: ac3, 48000 Hz, 5.1(side), fltp, 448 kb/s (default)"
    // "  Stream #0:2[0x1100](eng): Audio: aac (LC) ([15][0][0][0] / 0x000F), 48000 Hz, stereo, fltp"
    private static func parseStreamLine(_ line: String) -> StreamInfo? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("Stream #"), let audioRange = trimmed.range(of: ": Audio: ") else { return nil }
        let head = trimmed[..<audioRange.lowerBound]
        var language: String?
        if let open = head.lastIndex(of: "("), let close = head.lastIndex(of: ")"), open < close {
            language = String(head[head.index(after: open)..<close])
        }
        let rest = trimmed[audioRange.upperBound...]
        let codec = rest.prefix(while: { $0 != "," && $0 != " " })
        let fields = rest.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let channels = fields.lazy.compactMap(channelCount).first
        return StreamInfo(
            language: language, codec: String(codec), channels: channels, isDefault: trimmed.contains("(default)"))
    }

    private static func channelCount(_ field: String) -> Int? {
        let layout = field.prefix(while: { $0 != "(" })
        switch layout {
        case "mono": return 1
        case "stereo": return 2
        case "2.1", "3.0": return 3
        case "quad", "4.0", "3.1": return 4
        case "5.0", "4.1": return 5
        case "5.1": return 6
        case "6.1": return 7
        case "7.1": return 8
        default:
            if layout.hasSuffix(" channels"), let n = Int(layout.dropLast(" channels".count)) { return n }
            return nil
        }
    }

    private static func metadataValue(_ line: String, key: String) -> String? {
        let parts = line.split(separator: ":", maxSplits: 1)
        guard parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces) == key else { return nil }
        let value = parts[1].trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? nil : value
    }
}
