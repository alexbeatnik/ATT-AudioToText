import Foundation
import Testing

@testable import AudioToTextCore

struct AudioTrackTests {
    // Trimmed `ffmpeg -i` output of a real BDRip with three dubs.
    private let matroska = """
        Input #0, matroska,webm, from 'Film.mkv':
          Metadata:
            title           : Film (1997)
          Duration: 03:14:54.67, start: 0.000000, bitrate: 2733 kb/s
          Chapters:
            Chapter #0:0: start 0.000000, end 84.376000
              Metadata:
                title           : 00:00:00.000
          Stream #0:0: Video: h264 (High), yuv420p(progressive), 1024x576 [SAR 1:1 DAR 16:9], 23.98 fps (default)
            Metadata:
              DURATION        : 03:14:54.667000000
          Stream #0:1(ukr): Audio: ac3, 48000 Hz, 5.1(side), fltp, 448 kb/s (default) (forced)
            Metadata:
              title           : Postmodern [dub] - AC3 5.1 @ 448 kbps
              DURATION        : 03:14:54.656000000
          Stream #0:2(ukr): Audio: ac3, 48000 Hz, stereo, fltp, 192 kb/s
            Metadata:
              title           : 1+1 [voice-over] - AC3 2.0 @ 192 kbps
          Stream #0:3(eng): Audio: dts (DTS), 48000 Hz, 5.1(side), fltp, 1536 kb/s
          Stream #0:4(ukr): Subtitle: subrip (srt)
            Metadata:
              title           : Full
        At least one output file must be specified
        """

    private let avi = """
        Input #0, avi, from 'Episode.avi':
          Duration: 00:23:42.59, start: 0.000000, bitrate: 1969 kb/s
          Stream #0:0: Video: mpeg4 (Advanced Simple Profile) (XVID / 0x44495658), yuv420p, 720x400, 23.98 fps
          Stream #0:1: Audio: ac3 ([0] [0][0] / 0x2000), 48000 Hz, stereo, fltp, 192 kb/s
          Stream #0:2[0x1100]: Audio: mp3 (U[0][0][0] / 0x0055), 48000 Hz, mono, fltp, 128 kb/s
        At least one output file must be specified
        """

    @Test func parsesMatroskaStreams() throws {
        let info = FFmpegProbeParser.mediaInfo(from: matroska)
        let duration = try #require(info.duration)
        #expect(abs(duration - (3 * 3600 + 14 * 60 + 54.67)) < 0.001)

        let tracks = info.audioTracks
        #expect(tracks.map(\.index) == [0, 1, 2])
        #expect(tracks.map(\.language) == ["ukr", "ukr", "eng"])
        #expect(tracks.map(\.codec) == ["ac3", "ac3", "dts"])
        #expect(tracks.map(\.channels) == [6, 2, 6])
        #expect(tracks.map(\.isDefault) == [true, false, false])
        #expect(tracks[0].title == "Postmodern [dub] - AC3 5.1 @ 448 kbps")
        #expect(tracks[2].title == nil)
        #expect(tracks[0].displayName == "Ukrainian — Postmodern [dub] - AC3 5.1 @ 448 kbps")
        #expect(tracks[2].displayName == "English · DTS 5.1")
        #expect(AudioTrack.preferred(in: tracks)?.index == 0)
    }

    @Test func parsesUntaggedAVIStreams() {
        let tracks = FFmpegProbeParser.audioTracks(from: avi)
        #expect(tracks.count == 2)
        #expect(tracks.map(\.language) == [nil, nil])
        #expect(tracks.map(\.channels) == [2, 1])
        #expect(tracks[0].displayName == "Track 1 · AC3 stereo")
        #expect(tracks[1].displayName == "Track 2 · MP3 mono")
        // No default flag: the first track wins.
        #expect(AudioTrack.preferred(in: tracks)?.index == 0)
    }

    @Test func noStreamsMeansNoTracks() {
        #expect(FFmpegProbeParser.mediaInfo(from: "garbage.mkv: Invalid data found").audioTracks.isEmpty)
        #expect(FFmpegProbeParser.duration(from: "  Duration: N/A, bitrate: N/A") == nil)
    }

    @Test(arguments: [
        ("ukr", "uk"), ("uk", "uk"), ("eng", "en"), ("ger", "de"), ("fre", "fr"), ("jpn", "ja"), ("chi", "zh"),
    ])
    func mapsTrackLanguageToWhisper(code: String, expected: String) {
        #expect(AudioTrack(index: 0, language: code).whisperLanguage == expected)
    }

    @Test func unknownLanguageIsNotGuessed() {
        #expect(AudioTrack(index: 0, language: "und").whisperLanguage == nil)
        #expect(AudioTrack(index: 0, language: nil).whisperLanguage == nil)
        #expect(AudioTrack(index: 0, language: "xyz").whisperLanguage == nil)
    }
}
