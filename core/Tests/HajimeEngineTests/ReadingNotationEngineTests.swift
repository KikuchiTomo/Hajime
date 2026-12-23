import Foundation
import HajimeDomain
@testable import HajimeEngine
import KanaKanjiConverterModule
import Testing

/// 読みまで見て決まる書き方を，変換エンジンの候補に当てる
@Suite("読みまで見て決まる書き方(変換エンジンの候補)")
@MainActor
struct ReadingNotationEngineTests {
    private func candidate(_ elements: [DicdataElement]) -> KanaKanjiConverterModule.Candidate {
        .init(text: elements.map(\.word).joined(), value: -10, composingCount: .inputCount(elements.reduce(0) { $0 + $1.ruby.count }),
              lastMid: 0, data: elements)
    }

    private func element(_ word: String, _ ruby: String, metadata: DicdataElementMetadata = .empty) -> DicdataElement {
        .init(word: word, ruby: ruby, lcid: 1285, rcid: 1285, mid: 0, value: -5, metadata: metadata)
    }

    @Test("書き方だけを変え，読みと語の区切りはそのままにする")
    func rewritesWords() throws {
        let original = candidate([element("天気", "テンキ"), element("が良い", "ガイイ")])
        let rewritten = try #require(AzooKeyConverterSession.rewritten(original))
        #expect(rewritten.text == "天気がいい")
        #expect(rewritten.data.map(\.ruby) == original.data.map(\.ruby))
        #expect(rewritten.composingCount == original.composingCount)
    }

    @Test("数字で打った語は，打ったとおりの数字にする．かなで打った数と，学習した語は変えない")
    func keepsTypedDigits() throws {
        let typed = try #require(AzooKeyConverterSession.rewritten(candidate([element("九十七", "97"), element("歳", "サイ")])))
        #expect(typed.text == "97歳")
        let negative = try #require(AzooKeyConverterSession.rewritten(candidate([element("マイナス三", "-3"), element("度", "ド")])))
        #expect(negative.text == "-3度")
        #expect(AzooKeyConverterSession.rewritten(candidate([element("九十七", "キュウジュウナナ"), element("歳", "サイ")])) == nil)
        #expect(AzooKeyConverterSession.rewritten(candidate([element("⑨", "9")])) == nil)
        #expect(AzooKeyConverterSession.rewritten(candidate([element("九十七", "97", metadata: .isLearned)])) == nil)
    }

    @Test("学習した語，ユーザー辞書の語，語をつないだ文字と違う候補は変えない")
    func keepsChosenWords() {
        #expect(AzooKeyConverterSession.rewritten(candidate([element("良い", "イイ", metadata: .isLearned)])) == nil)
        #expect(AzooKeyConverterSession.rewritten(candidate([element("良い", "イイ", metadata: .isFromUserDictionary)])) == nil)
        #expect(AzooKeyConverterSession.rewritten(candidate([element("良い", "ヨイ")])) == nil)
        var replaced = candidate([element("良い", "イイ")])
        replaced.text = "良い!"
        #expect(AzooKeyConverterSession.rewritten(replaced) == nil)
    }
}
