import Testing

@testable import AudioToTextCore

struct TranscriptFormatterTests {
    let segments = [
        TranscriptSegment(start: 0, end: 2.5, text: " Привіт, світ."),
        TranscriptSegment(start: 2.5, end: 2.5, text: "   "),
        TranscriptSegment(start: 3661.042, end: 3662, text: " Second line "),
    ]

    @Test(arguments: [
        (0.0, ",", "00:00:00,000"),
        (1.5, ",", "00:00:01,500"),
        (59.9996, ".", "00:01:00.000"),
        (3661.042, ".", "01:01:01.042"),
        (-3, ",", "00:00:00,000"),
    ])
    func timestamp(seconds: Double, separator: String, expected: String) {
        #expect(TranscriptFormatter.timestamp(seconds, fractionSeparator: separator) == expected)
    }

    @Test func plainTextSkipsEmptySegmentsAndTrims() {
        #expect(TranscriptFormatter.plainText(segments) == "Привіт, світ.\nSecond line")
    }

    @Test func srtNumbersCuesFromOne() {
        let expected = """
            1
            00:00:00,000 --> 00:00:02,500
            Привіт, світ.

            2
            01:01:01,042 --> 01:01:02,000
            Second line

            """
        #expect(TranscriptFormatter.srt(segments) == expected)
    }

    @Test func vttHasHeaderAndDotSeparator() {
        let vtt = TranscriptFormatter.vtt(segments)
        #expect(vtt.hasPrefix("WEBVTT\n\n00:00:00.000 --> 00:00:02.500\nПривіт, світ.\n"))
        #expect(vtt.contains("01:01:01.042 --> 01:01:02.000\nSecond line"))
    }

    @Test func cueNeverEndsBeforeItStarts() {
        let srt = TranscriptFormatter.srt([TranscriptSegment(start: 5, end: 4, text: "x")])
        #expect(srt.contains("00:00:05,000 --> 00:00:05,000"))
    }

    @Test func timestampedTextPrefixesEachLine() {
        let short = [
            TranscriptSegment(start: 0, end: 2, text: " Привіт."),
            TranscriptSegment(start: 2, end: 2, text: " "),
            TranscriptSegment(start: 83.9, end: 90, text: "Далі"),
        ]
        #expect(TranscriptFormatter.timestampedText(short) == "[00:00] Привіт.\n[01:23] Далі")
        // An hour-long recording switches every line to H:MM:SS for alignment.
        #expect(TranscriptFormatter.timestampedText(segments).hasPrefix("[0:00:00] Привіт, світ.\n[1:01:01] "))
        #expect(TranscriptFormatter.timestampedText(short, includeHours: true).hasPrefix("[0:00:00] "))
    }

    @Test func renderMatchesFormat() {
        #expect(TranscriptFormatter.render(segments, as: .text) == TranscriptFormatter.plainText(segments))
        #expect(TranscriptFormat.srt.fileExtension == "srt")
    }
}
