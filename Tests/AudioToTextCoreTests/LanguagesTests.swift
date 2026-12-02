import Testing

@testable import AudioToTextCore

struct LanguagesTests {
    @Test func includesCommonLanguagesWithReadableNames() {
        #expect(WhisperLanguages.all.count > 90)
        #expect(WhisperLanguages.name(for: "uk") == "Ukrainian")
        #expect(WhisperLanguages.name(for: "en") == "English")
        #expect(WhisperLanguages.name(for: "auto") == "Auto-detect")
        #expect(WhisperLanguages.common.map(\.code) == WhisperLanguages.commonCodes)
    }

    @Test func commonAndOthersPartitionAll() {
        #expect(WhisperLanguages.common.count + WhisperLanguages.others.count == WhisperLanguages.all.count)
    }
}
