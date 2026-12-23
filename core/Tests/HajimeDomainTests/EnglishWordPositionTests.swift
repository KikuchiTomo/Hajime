import Foundation
import Testing
@testable import HajimeDomain

@Suite("英単語の候補の位置")
struct EnglishWordPositionTests {
    private func decoded(_ json: String) throws -> Settings {
        try JSONDecoder().decode(Settings.self, from: Data(json.utf8))
    }

    @Test("R-02: 既定は日本語の文との差が小さい英単語が 2 番目，ほかの語が 3 番目(3 文字から)")
    func defaults() throws {
        let settings = try decoded("{}")
        #expect(settings.commonEnglishWordPosition == DefaultSettings.commonEnglishWordPosition)
        #expect(settings.otherEnglishWordPosition == DefaultSettings.otherEnglishWordPosition)
        #expect(settings.otherEnglishWordMinimumLength == DefaultSettings.otherEnglishWordMinimumLength)
        #expect(settings.commonEnglishWordOffset == 1)
        #expect(settings.otherEnglishWordOffset == 2)
        #expect(settings.otherEnglishWordMinimumLength == 3)
    }

    @Test("R-02: 範囲の外の値は読むときに範囲に収める(第 1 候補にはしない)")
    func clampsOnDecode() throws {
        let low = try decoded(#"{"commonEnglishWordPosition": 0, "otherEnglishWordPosition": 1, "otherEnglishWordMinimumLength": 1}"#)
        #expect(low.commonEnglishWordPosition == DefaultSettings.englishWordPositionRange.lowerBound)
        #expect(low.commonEnglishWordPosition >= 2)
        #expect(low.otherEnglishWordPosition == DefaultSettings.otherEnglishWordPositionRange.lowerBound)
        #expect(low.otherEnglishWordMinimumLength == DefaultSettings.otherEnglishWordMinimumLengthRange.lowerBound)
        let high = try decoded(#"{"commonEnglishWordPosition": 99, "otherEnglishWordPosition": 99, "otherEnglishWordMinimumLength": 99}"#)
        #expect(high.commonEnglishWordPosition == DefaultSettings.englishWordPositionRange.upperBound)
        #expect(high.otherEnglishWordPosition == DefaultSettings.hiddenEnglishWordPosition)
        #expect(high.otherEnglishWordMinimumLength == DefaultSettings.otherEnglishWordMinimumLengthRange.upperBound)
        // 数でない値は既定値のまま
        let invalid = try decoded(#"{"commonEnglishWordPosition": "second", "otherEnglishWordPosition": null}"#)
        #expect(invalid.commonEnglishWordPosition == DefaultSettings.commonEnglishWordPosition)
        #expect(invalid.otherEnglishWordPosition == DefaultSettings.otherEnglishWordPosition)
    }

    @Test("R-02: 「表示しない」を表す値は変えない(設定のファイルに書いてある値の意味が変わるため)．選べる位置とは重ならない")
    func hiddenValueIsFixed() {
        #expect(DefaultSettings.hiddenEnglishWordPosition == 10)
        #expect(!DefaultSettings.englishWordPositionRange.contains(DefaultSettings.hiddenEnglishWordPosition))
        #expect(DefaultSettings.otherEnglishWordPositionRange.upperBound == DefaultSettings.hiddenEnglishWordPosition)
        #expect(DefaultSettings.otherEnglishWordPositionRange.lowerBound == DefaultSettings.englishWordPositionRange.lowerBound)
    }

    @Test("R-02: 範囲の上の端は「表示しない」．書き出して読み直しても変わらない")
    func hiddenRoundTrips() throws {
        var settings = Settings()
        settings.commonEnglishWordPosition = 3
        settings.otherEnglishWordPosition = DefaultSettings.hiddenEnglishWordPosition
        settings.otherEnglishWordMinimumLength = 6
        #expect(settings.otherEnglishWordOffset == nil)
        let again = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(settings))
        #expect(again.commonEnglishWordPosition == 3)
        #expect(again.otherEnglishWordOffset == nil)
        #expect(again.otherEnglishWordMinimumLength == 6)
        #expect(again.unknownFields.isEmpty)
        // 範囲のいちばん後ろの位置は「表示しない」の手前
        settings.otherEnglishWordPosition = DefaultSettings.englishWordPositionRange.upperBound
        #expect(settings.otherEnglishWordOffset == DefaultSettings.englishWordPositionRange.upperBound - 1)
    }
}
