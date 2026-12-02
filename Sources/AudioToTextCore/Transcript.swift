import Foundation

/// One recognized piece of speech with its position in the source media.
public struct TranscriptSegment: Sendable, Equatable {
    public var start: TimeInterval
    public var end: TimeInterval
    public var text: String

    public init(start: TimeInterval, end: TimeInterval, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }
}

/// Formats the transcript can be exported to.
public enum TranscriptFormat: String, CaseIterable, Sendable, Identifiable {
    case text
    case srt
    case vtt

    public var id: String { rawValue }

    public var fileExtension: String {
        switch self {
        case .text: "txt"
        case .srt: "srt"
        case .vtt: "vtt"
        }
    }

    public var displayName: String {
        switch self {
        case .text: "Plain Text (.txt)"
        case .srt: "Subtitles (.srt)"
        case .vtt: "WebVTT Subtitles (.vtt)"
        }
    }
}

public enum TranscriptFormatter {
    public static func render(_ segments: [TranscriptSegment], as format: TranscriptFormat) -> String {
        switch format {
        case .text: plainText(segments)
        case .srt: srt(segments)
        case .vtt: vtt(segments)
        }
    }

    /// One segment per line, like `whisper-cli -otxt`, which keeps long
    /// transcripts readable without inventing paragraph breaks.
    public static func plainText(_ segments: [TranscriptSegment]) -> String {
        segments
            .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    public static func srt(_ segments: [TranscriptSegment]) -> String {
        cues(segments).enumerated().map { index, cue in
            "\(index + 1)\n\(timestamp(cue.start, fractionSeparator: ",")) --> "
                + "\(timestamp(cue.end, fractionSeparator: ","))\n\(cue.text)\n"
        }
        .joined(separator: "\n")
    }

    public static func vtt(_ segments: [TranscriptSegment]) -> String {
        let body = cues(segments).map { cue in
            "\(timestamp(cue.start, fractionSeparator: ".")) --> \(timestamp(cue.end, fractionSeparator: "."))\n\(cue.text)\n"
        }
        return (["WEBVTT\n"] + body).joined(separator: "\n")
    }

    /// One line per segment, each prefixed with when it was said:
    /// `[01:23] text`, or `[1:01:23] text` when the media is an hour or longer.
    /// - Parameter includeHours: nil decides from the last segment's end time.
    public static func timestampedText(_ segments: [TranscriptSegment], includeHours: Bool? = nil) -> String {
        let hours = includeHours ?? ((segments.last?.end ?? 0) >= 3600)
        return segments.compactMap { timestampedLine($0, includeHours: hours) }.joined(separator: "\n")
    }

    /// nil for segments with no text, which are skipped everywhere.
    public static func timestampedLine(_ segment: TranscriptSegment, includeHours: Bool) -> String? {
        let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return "[\(clock(segment.start, includeHours: includeHours))] \(text)"
    }

    /// `MM:SS` or `H:MM:SS`, rounded down to whole seconds so a line never
    /// claims to start after the speech actually begins.
    public static func clock(_ seconds: TimeInterval, includeHours: Bool) -> String {
        let total = Int(max(0, seconds))
        if includeHours {
            return String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
        }
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    /// `HH:MM:SS<sep>mmm` — SRT uses a comma before the milliseconds, WebVTT a dot.
    public static func timestamp(_ seconds: TimeInterval, fractionSeparator: String) -> String {
        let totalMs = Int((max(0, seconds) * 1000).rounded())
        let ms = totalMs % 1000
        let s = (totalMs / 1000) % 60
        let m = (totalMs / 60_000) % 60
        let h = totalMs / 3_600_000
        return String(format: "%02d:%02d:%02d%@%03d", h, m, s, fractionSeparator, ms)
    }

    // Subtitle players choke on empty cues and on cues that end before they
    // start, both of which whisper occasionally produces.
    private static func cues(_ segments: [TranscriptSegment]) -> [TranscriptSegment] {
        segments.compactMap { segment in
            let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return TranscriptSegment(start: segment.start, end: max(segment.start, segment.end), text: text)
        }
    }
}
