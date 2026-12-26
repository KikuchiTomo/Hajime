import Foundation
import Testing
@testable import HajimeDomain

@Suite("英語か日本語かの見分け")
struct WordLanguageTests {
    private func evidence(_ keys: String, english: Bool, reading: String? = "よみ", plausibility: Double = -4, offensive: Bool = false) -> WordLanguageJudge.Evidence {
        .init(keys: keys, isEnglishWord: english, reading: reading, plausibilityPerCharacter: plausibility, isOffensive: offensive)
    }

    @Test("R-05: 英字入力(自動)の見分け．読めない語は英語，辞書にない語はもっともらしさ，両方に読める語は前の語")
    func englishFirst() {
        // 読みの長さでは見分けない(英単語にしない文字数を 0 にする)
        let judge = WordLanguageJudge(settings: WordLanguageSettings(), mode: .englishFirst, japaneseReadingLength: 0)
        #expect(judge.decide(evidence("hello", english: true, reading: nil), context: .afterJapanese) == .english)
        #expect(judge.decide(evidence("kyou", english: false), context: .sentenceStart) == .japanese)
        #expect(judge.decide(evidence("kathio", english: false, plausibility: -12), context: .sentenceStart) == .english)
        #expect(judge.decide(evidence("make", english: true), context: .sentenceStart) == .english)
        #expect(judge.decide(evidence("make", english: true), context: .afterEnglish) == .english)
        #expect(judge.decide(evidence("make", english: true), context: .afterJapanese) == .japanese)
    }

    @Test("R-02: ローマ字入力の見分け．辞書にない語は日本語，両方に読める語は前が英語のときだけ英語")
    func japaneseFirst() {
        let judge = WordLanguageJudge(settings: WordLanguageSettings(), mode: .japaneseFirst)
        #expect(judge.decide(evidence("kathio", english: false, plausibility: -12), context: .afterEnglish) == .japanese)
        #expect(judge.decide(evidence("make", english: true), context: .sentenceStart) == .japanese)
        #expect(judge.decide(evidence("make", english: true), context: .afterEnglish) == .english)
        // 英語の辞書にあって，読みが日本語として読めない語(「file」→ ふぃぇ)は，前が日本語でも英語．利用者が日本語に決めた語は日本語
        #expect(judge.decide(evidence("file", english: true, reading: "ふぃぇ", plausibility: -11), context: .afterJapanese) == .english)
        #expect(judge.decide(evidence("file", english: false, reading: "ふぃぇ", plausibility: -11), context: .afterJapanese) == .japanese)
        // 長い読みは 1 文字あたりでは日本語に見える(「donation」→ どなちおん は -7.4)．読み全体のもっともらしさでも比べる
        #expect(judge.decide(evidence("donation", english: true, reading: "どなちおん", plausibility: -7.4), context: .afterJapanese) == .english)
        #expect(WordLanguageJudge.readsUnlikeJapanese(plausibilityPerCharacter: -7.4, readingCount: 5))
        #expect(!WordLanguageJudge.readsUnlikeJapanese(plausibilityPerCharacter: -7.4, readingCount: 2))
        #expect(!WordLanguageJudge.readsUnlikeJapanese(plausibilityPerCharacter: -3.2, readingCount: 6))
        var japanese = WordLanguageSettings()
        japanese.japaneseWords = ["file"]
        #expect(WordLanguageJudge(settings: japanese, mode: .japaneseFirst)
            .decide(evidence("file", english: true, reading: "ふぃぇ", plausibility: -11), context: .afterJapanese) == .japanese)
        // 短い語(「no」)は前が英語でも日本語．利用者が英語に決めた語は英語
        #expect(judge.decide(evidence("no", english: true, reading: "の"), context: .afterEnglish) == .japanese)
        var settings = WordLanguageSettings()
        settings.englishWords = ["no"]
        #expect(WordLanguageJudge(settings: settings, mode: .japaneseFirst).decide(evidence("no", english: true, reading: "の"), context: .afterEnglish) == .english)
        // 英字入力(自動)では今までどおり
        #expect(WordLanguageJudge(settings: WordLanguageSettings(), mode: .englishFirst).decide(evidence("no", english: true, reading: "の"), context: .afterEnglish) == .english)
    }

    @Test("R-02: ローマ字入力では，英字の語のあとによく続く日本語の語(「から」「まで」)は前が英語でも日本語にする")
    func wordAfterEnglish() {
        let judge = WordLanguageJudge(settings: WordLanguageSettings(), mode: .japaneseFirst)
        #expect(judge.decide(evidence("kara", english: true, reading: "から"), context: .afterEnglish) == .japanese)
        #expect(judge.decide(evidence("made", english: true, reading: "まで"), context: .afterEnglish) == .japanese)
        // 助詞などで始まるだけの語(「game」→ がめ)は前の語で見分ける
        #expect(judge.decide(evidence("game", english: true, reading: "がめ"), context: .afterEnglish) == .english)
        // 利用者が英語に決めた語と，英字入力(自動)は今までどおり
        var settings = WordLanguageSettings()
        settings.englishWords = ["kara"]
        #expect(WordLanguageJudge(settings: settings, mode: .japaneseFirst).decide(evidence("kara", english: true, reading: "から"), context: .afterEnglish) == .english)
        #expect(WordLanguageJudge(settings: WordLanguageSettings(), mode: .englishFirst).decide(evidence("made", english: true, reading: "まで"), context: .afterEnglish) == .english)
    }

    @Test("R-02: ローマ字入力では，前が英語でも，英語の文であまり使わない語で，日本語として読んだほうがはっきりもっともらしい語は日本語にする")
    func japaneseAfterEnglish() {
        let judge = WordLanguageJudge(settings: WordLanguageSettings(), mode: .japaneseFirst)
        func word(_ keys: String, _ reading: String, advantage: Double?, size: Int?) -> WordLanguageJudge.Evidence {
            var value = evidence(keys, english: true, reading: reading)
            value.englishAdvantage = advantage
            value.vocabularySize = size
            return value
        }
        // まれな英単語(size 60)で，日本語として読んだほうがはっきりもっともらしい語(「hello kana」の かな)は日本語．データに無い語もまれな語とみなす
        #expect(judge.decide(word("kana", "かな", advantage: -4.3, size: 60), context: .afterEnglish) == .japanese)
        #expect(judge.decide(word("kana", "かな", advantage: -4.3, size: nil), context: .afterEnglish) == .japanese)
        // よく使う英単語は，日本語の点がはっきり上でも英語(「Let's take」の take，「We are」の are)
        #expect(judge.decide(word("take", "たけ", advantage: -3.0, size: 35), context: .afterEnglish) == .english)
        #expect(judge.decide(word("are", "あれ", advantage: -6.2, size: DefaultSettings.commonEnglishVocabularySize), context: .afterEnglish) == .english)
        // まれな語でも，差が境目までの語と，比べられなかった語は英語
        #expect(judge.decide(word("kana", "かな", advantage: -DefaultSettings.wholeEnglishWordMargin, size: 60), context: .afterEnglish) == .english)
        #expect(judge.decide(word("kana", "かな", advantage: nil, size: 60), context: .afterEnglish) == .english)
        // 前が英語のときだけ．英字入力(自動)と利用者の決まりは今までどおり
        #expect(judge.decide(word("make", "まけ", advantage: nil, size: 35), context: .afterJapanese) == .japanese)
        #expect(WordLanguageJudge(settings: WordLanguageSettings(), mode: .englishFirst).decide(word("kana", "かな", advantage: -4.3, size: 60), context: .afterEnglish) == .english)
        var settings = WordLanguageSettings()
        settings.rules = [WordLanguageRule(word: "kana", context: .afterEnglish, language: .english)]
        #expect(WordLanguageJudge(settings: settings, mode: .japaneseFirst).decide(word("kana", "かな", advantage: -4.3, size: 60), context: .afterEnglish) == .english)
    }

    @Test("R-02: 読みが英単語にしない文字数以下の語は，前が英語でなければ日本語にする")
    func shortReading() {
        let judge = WordLanguageJudge(settings: WordLanguageSettings(), mode: .englishFirst, japaneseReadingLength: 2)
        #expect(judge.decide(evidence("make", english: true, reading: "まけ"), context: .sentenceStart) == .japanese)
        #expect(judge.decide(evidence("make", english: true, reading: "まけ"), context: .afterEnglish) == .english)
        #expect(judge.decide(evidence("shine", english: true, reading: "しね", offensive: true), context: .sentenceStart) == .english)
        #expect(judge.decide(evidence("sense", english: true, reading: "せんせ"), context: .sentenceStart) == .english)
    }

    @Test("R-05: 英字入力のライブ変換は，英語の辞書の語だけを英語にする")
    func dictionaryOnly() {
        let judge = WordLanguageJudge(settings: WordLanguageSettings(), mode: .dictionaryOnly)
        #expect(judge.decide(evidence("make", english: true), context: .afterJapanese) == .english)
        #expect(judge.decide(evidence("kathio", english: false, plausibility: -12), context: .afterEnglish) == .japanese)
    }

    @Test("R-02: 不適切な語は，前の手がかりが無ければ日本語にしない．設定で切れる")
    func offensive() {
        var settings = WordLanguageSettings()
        let shine = evidence("shine", english: true, reading: "しね", offensive: true)
        #expect(WordLanguageJudge(settings: settings, mode: .japaneseFirst).decide(shine, context: .sentenceStart) == .english)
        #expect(WordLanguageJudge(settings: settings, mode: .japaneseFirst).decide(shine, context: .afterJapanese) == .japanese)
        settings.avoidsOffensive = false
        #expect(WordLanguageJudge(settings: settings, mode: .japaneseFirst).decide(shine, context: .sentenceStart) == .japanese)
    }

    @Test("R-02: 利用者の語と決まりは，ほかの手がかりより先に使う")
    func userEntries() {
        var settings = WordLanguageSettings()
        settings.englishWords = ["kore"]
        settings.japaneseWords = ["make"]
        settings.rules = [WordLanguageRule(word: "same", context: .afterJapanese, language: .english)]
        let judge = WordLanguageJudge(settings: settings, mode: .englishFirst, japaneseReadingLength: 0)
        #expect(judge.decide(evidence("kore", english: false), context: .afterJapanese) == .english)
        #expect(judge.decide(evidence("Make", english: true), context: .afterEnglish) == .japanese)
        #expect(judge.decide(evidence("same", english: true), context: .afterJapanese) == .english)
        #expect(judge.decide(evidence("same", english: true), context: .sentenceStart) == .english)
    }

    @Test("前の文字列から手がかりを決める", arguments: [
        (nil, WordLanguageContext.sentenceStart), ("", .sentenceStart), ("Let's ", .afterEnglish), ("v2 ", .afterEnglish),
        ("試合に", .afterJapanese), ("カタカナ　", .afterJapanese), ("「", .sentenceStart),
        // 空白を挟まずに英字の語に続けて打つ語は，日本語の文で英字の語に付けた助詞など(「PC」+「から」)
        ("PC", .afterJapanese), ("v2", .afterJapanese), ("これは PC", .afterJapanese), ("Let's\n", .sentenceStart),
    ] as [(String?, WordLanguageContext)])
    func context(text: String?, expected: WordLanguageContext) {
        #expect(WordLanguageContext.of(precedingText: text) == expected)
    }

    @Test("設定は崩れた語と決まりを捨て，小文字にそろえ，同じものを重ねない")
    func decoding() throws {
        let json = """
        {"englishWords": ["Make", "make", "日本", ""], "japaneseWords": ["kore"],
         "rules": [{"word": "same", "context": "afterJapanese", "language": "english"}, {"word": 1},
                   {"word": "same", "context": "afterJapanese", "language": "japanese"}],
         "usesContext": false}
        """
        let settings = try JSONDecoder().decode(WordLanguageSettings.self, from: Data(json.utf8))
        #expect(settings.englishWords == ["make"])
        #expect(settings.japaneseWords == ["kore"])
        #expect(settings.rules == [WordLanguageRule(word: "same", context: .afterJapanese, language: .japanese)])
        #expect(!settings.usesContext)
        #expect(settings.avoidsOffensive)
        let round = try JSONDecoder().decode(WordLanguageSettings.self, from: JSONEncoder().encode(settings))
        #expect(round == settings)
    }
}
