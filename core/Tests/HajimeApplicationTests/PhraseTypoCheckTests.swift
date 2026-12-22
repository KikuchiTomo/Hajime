@testable import HajimeDomain
import HajimeTestSupport
import Testing

/// 本物の言語モデルでの見分け方は hajime-playground --evaluate-learning-typos で確かめる
@Suite("R-33: 確定した語句に打ち間違いらしい所があるか")
struct PhraseTypoCheckTests {
    /// 「読み:表記 読み:表記」の形で書いた語の並び．読みと同じなら表記だけ
    private static func words(_ text: String) -> [PhraseTypoCheck.Word] {
        text.split(separator: " ").map { part in
            let sides = part.split(separator: ":").map(String.init)
            return .init(text: sides[sides.count - 1], reading: sides[0])
        }
    }

    @Test("読みのかなのあとに短い英小文字が残っていれば，打ち間違いとみる", arguments: [
        "よろしく おねがい:お願い し m す", "おせわ:お世話 に なって おりま s", "だいじょうぶ:大丈夫 で s う", "ありがとうござい m した:下",
    ])
    func strayLetters(phrase: String) {
        #expect(PhraseTypoCheck(model: nil).looksMistyped(Self.words(phrase)))
    }

    @Test("英単語・大文字の略語・文頭の英字は，打ち間違いとみない．言語モデルが無ければ，かなの並びは見ない", arguments: [
        "これ は python で かく:書く", "きょう:今日 は PC で", "きょう:今日 は pc:PC で", "x じく:軸 の あたい:値", "iPhone の けーす:ケース", "おつかれさま:お疲れ様 で そ",
    ])
    func words(phrase: String) {
        #expect(!PhraseTypoCheck(model: nil).looksMistyped(Self.words(phrase)))
    }

    @Test("かな 1 字を直すか，短い漢字をかなに戻すと文字のつながりがはっきり自然になれば，打ち間違いとみる")
    func unnaturalKana() throws {
        let model = try LanguageModelTableWriter.model(["様で": -1, "です": -1, "す。": -1, "すみ": -1, "みま": -1, "ませ": -1, "せん": -1, "ん。": -1])
        let check = PhraseTypoCheck(model: model)
        #expect(check.looksMistyped(Self.words("おつかれさま:お疲れ様 で そ")))
        #expect(!check.looksMistyped(Self.words("おつかれさま:お疲れ様 で す")))
        #expect(check.looksMistyped(Self.words("すみ ませ せん:線")))
        #expect(!check.looksMistyped(Self.words("すみません")))
        // 1 つの語として学んだ語句は，すべてのかなを見る
        #expect(check.looksMistyped(phrase: "お疲れ様でそ", reading: "おつかれさまでそ"))
        #expect(!check.looksMistyped(phrase: "お疲れ様です", reading: "おつかれさまです"))
    }
}
