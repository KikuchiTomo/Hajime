import Foundation
import Testing
@testable import HajimeInference

@Suite("語の分け方(SentencePiece)")
struct TokenizerTests {
    /// 試験用の語彙．点数はすべて 0(nihongoKit と同じ)．バイトのトークンは 0xC3 と 0xA9 だけ
    static func tokenizer(addsSpacePrefix: Bool = false, userDefined: [String] = []) -> SentencePieceTokenizer {
        var pieces = ["<s>", "</s>", "<unk>", "a", "b", "c", "ab", "bc", "abc", "▁", "▁a", "か", "な", "かな", "<0xC3>", "<0xA9>", "<", ">", "s"]
        var kinds: [SentencePieceTokenizer.Kind] = [.control, .control, .unknown] + Array(repeating: .normal, count: 11) + [.byte, .byte, .normal, .normal, .normal]
        for piece in userDefined {
            pieces.append(piece)
            kinds.append(.userDefined)
        }
        return SentencePieceTokenizer(pieces: pieces.map { Array($0.utf8) }, kinds: kinds, scores: Array(repeating: 0, count: pieces.count),
                                      bosToken: 0, eosToken: 1, unknownToken: 2, addsBOS: false, addsEOS: false,
                                      addsSpacePrefix: addsSpacePrefix)
    }

    func names(_ tokenizer: SentencePieceTokenizer, _ tokens: [Int32]) -> [String] {
        tokens.map { String(decoding: tokenizer.pieces[Int($0)], as: UTF8.self) }
    }

    @Test("点数が同じなら左の並びから結ぶ")
    func mergesLeftFirst() {
        let tokenizer = Self.tokenizer()
        #expect(names(tokenizer, tokenizer.tokenize("abc", addSpecial: false, parseSpecial: false)) == ["abc"])
        #expect(names(tokenizer, tokenizer.tokenize("bcab", addSpecial: false, parseSpecial: false)) == ["bc", "ab"])
        #expect(names(tokenizer, tokenizer.tokenize("cabc", addSpecial: false, parseSpecial: false)) == ["c", "abc"])
        #expect(names(tokenizer, tokenizer.tokenize("かなかな", addSpecial: false, parseSpecial: false)) == ["かな", "かな"])
    }

    @Test("語彙に無い文字はバイトのトークンにする")
    func byteFallback() {
        let tokenizer = Self.tokenizer()
        #expect(names(tokenizer, tokenizer.tokenize("aé", addSpecial: false, parseSpecial: false)) == ["a", "<0xC3>", "<0xA9>"])
        // バイトのトークンも 1 バイトの文字列も無いバイトは未知のトークン
        #expect(names(tokenizer, tokenizer.tokenize("d", addSpecial: false, parseSpecial: false)) == ["<unk>"])
    }

    @Test("空白は ▁ にし，add_space_prefix なら先頭に空白を足す")
    func whitespace() {
        let plain = Self.tokenizer()
        #expect(names(plain, plain.tokenize("b a", addSpecial: false, parseSpecial: false)) == ["b", "▁a"])
        let prefixed = Self.tokenizer(addsSpacePrefix: true)
        #expect(names(prefixed, prefixed.tokenize("a", addSpecial: false, parseSpecial: false)) == ["▁a"])
    }

    @Test("制御のトークンの文字列は parse_special のときだけトークンにする")
    func specialTokens() {
        let tokenizer = Self.tokenizer()
        #expect(names(tokenizer, tokenizer.tokenize("a<s>", addSpecial: false, parseSpecial: false)) == ["a", "<", "s", ">"])
        #expect(names(tokenizer, tokenizer.tokenize("a<s>b", addSpecial: false, parseSpecial: true)) == ["a", "<s>", "b"])
    }

    @Test("利用者の定めたトークンは parse_special が偽でも先に切り出す")
    func userDefinedTokens() {
        let tokenizer = Self.tokenizer(userDefined: ["bca"])
        #expect(names(tokenizer, tokenizer.tokenize("abcab", addSpecial: false, parseSpecial: false)) == ["a", "bca", "b"])
    }

    @Test("BOS と EOS はモデルの決まりのときだけ付ける")
    func specialAddition() {
        let tokenizer = SentencePieceTokenizer(pieces: [[0x61]], kinds: [.normal], scores: [0], bosToken: 0, eosToken: 0, unknownToken: 0,
                                               addsBOS: true, addsEOS: false, addsSpacePrefix: false)
        #expect(tokenizer.tokenize("a", addSpecial: true, parseSpecial: false) == [0, 0])
        #expect(tokenizer.tokenize("a", addSpecial: false, parseSpecial: false) == [0])
    }

    @Test("Unicode の正規化で同じになる文字列も，バイトが違えば別のトークン")
    func comparesBytes() {
        let composed = "が"
        let decomposed = "か\u{3099}"
        let tokenizer = SentencePieceTokenizer(pieces: [Array("<unk>".utf8), Array(composed.utf8), Array("か".utf8), [0xE3], [0x82], [0x99]],
                                               kinds: [.unknown, .normal, .normal, .normal, .normal, .normal], scores: Array(repeating: 0, count: 6),
                                               bosToken: 0, eosToken: 0, unknownToken: 0, addsBOS: false, addsEOS: false, addsSpacePrefix: false)
        #expect(tokenizer.tokenize(composed, addSpecial: false, parseSpecial: false) == [1])
        // 濁点(U+3099)は語彙に無いので，バイト(<0xXX> が無いので 1 バイトの文字列)のトークンになる
        #expect(tokenizer.tokenize(decomposed, addSpecial: false, parseSpecial: false) == [2, 3, 4, 5])
        #expect(tokenizer.decode([1, 2]) == "がか")
    }
}
