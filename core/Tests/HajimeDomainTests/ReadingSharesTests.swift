import Foundation
import HajimeDomain
import Testing

@Suite("その読みで読む割合")
struct ReadingSharesTests {
    private let shares = try! ReadingShares(text: "ヒョウ\t氷\t-7\nリヤク\t利益\t-8\nシャ\t車\t-7.5\n")

    private func word(_ surface: String, _ ruby: String, _ kind: ReadingShares.Word.Kind, holdsNext: Bool = true, joinsPrevious: Bool = true, function: Bool = false) -> ReadingShares.Word {
        .init(surface: surface, ruby: ruby, kind: kind, holdsNext: holdsNext, joinsPrevious: joinsPrevious, startsWithFunctionWord: function)
    }

    private var no: ReadingShares.Word { word("の", "ノ", .other, holdsNext: false, joinsPrevious: false, function: true) }

    @Test("助詞の前に 1 語で立つ漢字は，その読みで読む割合を足す(氷の上: ひょうのうえ)")
    func standing() {
        #expect(shares.score(of: [word("氷", "ヒョウ", .standing), no], includesStanding: true, preceding: "この") == -7)
        // いちばんよく使う読みと，データに無い語は 0
        #expect(shares.score(of: [word("氷", "コオリ", .standing), no], includesStanding: true, preceding: "") == 0)
        #expect(shares.score(of: [word("表", "ヒョウ", .standing), no], includesStanding: true, preceding: "") == 0)
    }

    @Test("漢字 1 字の語が前後の体言に付いているときは足さない(流氷，救急車)")
    func attached() {
        #expect(shares.score(of: [word("救急", "キュウキュウ", .standing), word("車", "シャ", .attaching), no], includesStanding: true, preceding: "") == 0)
        #expect(shares.score(of: [word("氷", "ヒョウ", .standing), word("点", "テン", .standing)], includesStanding: true, preceding: "") == 0)
        #expect(shares.score(of: [no, word("車", "シャ", .attaching), no], includesStanding: true, preceding: "") == -7.5)
    }

    @Test("後ろが助詞・助動詞・記号でなければ足さない(熟語の 車|見，送りがなで割れた 氷|しね)")
    func followedByContentWord() {
        #expect(shares.score(of: [word("車", "シャ", .attaching), word("見", "ミ", .other)], includesStanding: true, preceding: "") == 0)
        #expect(shares.score(of: [word("氷", "ヒョウ", .standing), word("しね", "シネ", .other)], includesStanding: true, preceding: "") == 0)
    }

    @Test("漢字 1 字の語を 2 つ並べて知られた 1 語の字になり，読みがその語のものでなければ足す(雨|音 = あめ|ね)．前後に漢字が続けば足さない")
    func joined() throws {
        let shares = try ReadingShares(text: "アメネ\t雨音\tjoined\t-3.64\n")
        let rain = word("雨", "アメ", .standing), sound = word("音", "ネ", .standing)
        #expect(abs(shares.score(of: [rain, sound], includesStanding: true, preceding: "") + 3.64) < 0.001)
        #expect(abs(shares.score(of: [rain, sound, no], includesStanding: false, preceding: "") + 3.64) < 0.001)
        #expect(shares.score(of: [rain, sound, word("楽", "ガク", .standing)], includesStanding: true, preceding: "") == 0)
        #expect(shares.score(of: [word("雨", "アマ", .standing), word("音", "オト", .standing)], includesStanding: true, preceding: "") == 0)
        #expect(shares.score(of: [word("雨音", "アマオト", .standing)], includesStanding: true, preceding: "") == 0)
    }

    @Test("入力位置の前が体言なら，最初の語はそれに付くので足さない(救急|車)．助詞なら足す(この|車)")
    func preceding() {
        #expect(shares.score(of: [word("車", "シャ", .attaching)], includesStanding: true, preceding: "救急") == 0)
        #expect(shares.score(of: [word("車", "シャ", .attaching)], includesStanding: true, preceding: "この") == -7.5)
    }

    @Test("欄の先頭では，行の先頭が付く語から始まる割合より下には下げない(症という)．先頭でない語は変わらない")
    func fieldStart() {
        let floor = log(DefaultSettings.attachedLineStartShare)
        for word in [word("氷", "ヒョウ", .standing), word("車", "シャ", .attaching)] {
            let start = shares.score(of: [word, no], includesStanding: true, preceding: "")
            #expect(start > floor && start < floor + 0.2)
        }
        #expect(shares.score(of: [no, word("氷", "ヒョウ", .standing), no], includesStanding: true, preceding: "") == -7)
    }

    @Test("行の先頭での割合の行があれば，欄の先頭ではそれを使う(症により)．先頭でない語と，前に文字があるときは変わらない")
    func lineStart() throws {
        let shares = try ReadingShares(text: "ショウ\t症\t-9.82\nショウ\t症\tstart\t0\n")
        let illness = word("症", "ショウ", .attaching)
        #expect(shares.score(of: [illness, no], includesStanding: true, preceding: "") == 0)
        // 1 字だけの入力には使わない
        #expect(shares.score(of: [illness], includesStanding: true, preceding: "") < -4)
        #expect(abs(shares.score(of: [no, illness, no], includesStanding: true, preceding: "") + 9.82) < 0.001)
        #expect(abs(shares.score(of: [illness, no], includesStanding: true, preceding: "この") + 9.82) < 0.001)
    }

    @Test("前が分からないときは，1 語で立つ品詞の語には前の体言の続きである割合で混ぜて足し，付く語の品詞の語には足さない．入力の途中の語は変わらない")
    func unknownPreceding() {
        let single = shares.score(of: [word("氷", "ヒョウ", .standing), no], includesStanding: true, preceding: nil)
        #expect(abs(single - log((1 - DefaultSettings.attachedStartShare) * exp(-7) + DefaultSettings.attachedStartShare)) < 0.001)
        #expect(shares.score(of: [word("車", "シャ", .attaching), no], includesStanding: true, preceding: nil) == 0)
        #expect(shares.score(of: [no, word("車", "シャ", .attaching), no], includesStanding: true, preceding: nil) == -7.5)
    }

    @Test("後ろに体言が続くときだけの活用の形は，体言が続かなければ足す(入: はい)")
    func stem() throws {
        let shares = try ReadingShares(text: "ハイ\t入\tstem\t-11\nウエ\t上\tstem\t-11\n")
        let stem = word("入", "ハイ", .stem)
        #expect(shares.score(of: [stem], includesStanding: false, preceding: "") == -11)
        // 後ろがひらがななら，送りがな(下|した，帰|れた)かもしれないので足さない
        #expect(shares.score(of: [stem, no], includesStanding: false, preceding: "") == 0)
        #expect(shares.score(of: [stem, word("した", "シタ", .other)], includesStanding: false, preceding: "") == 0)
        // つながった 1 語(蹴|散らす)かもしれないので足さない．記号の前は，文の終わりと同じ
        #expect(shares.score(of: [stem, word("散らす", "チラス", .other)], includesStanding: false, preceding: "") == 0)
        #expect(shares.score(of: [stem, word("。", "。", .other, function: true)], includesStanding: false, preceding: "") == -11)
        #expect(shares.score(of: [stem, word("所", "トコ", .standing)], includesStanding: false, preceding: "") == 0)
        // 同じ字と読みの体言(上 = うえ)には足さない
        #expect(shares.score(of: [word("上", "ウエ", .standing), no], includesStanding: true, preceding: "") == 0)
    }

    @Test("体言と助詞をつないだ 1 語は，助詞を除いて引く(氷の)")
    func chunk() {
        #expect(shares.score(of: [word("氷の", "ヒョウノ", .standing, holdsNext: false), word("上", "ウエ", .standing)], includesStanding: true, preceding: "この") == -7)
    }

    @Test("辞書の値に割合が入っている点には，1 語で立つ体言の語を足さない")
    func excludesStanding() {
        #expect(shares.score(of: [word("利益", "リヤク", .standing)], includesStanding: true, preceding: "") == -8)
        #expect(shares.score(of: [word("利益", "リヤク", .standing)], includesStanding: false, preceding: "") == 0)
        #expect(shares.score(of: [word("車", "シャ", .attaching), no], includesStanding: false, preceding: "この") == -7.5)
    }

    @Test("形の正しくないデータは読まない", arguments: ["ヒョウ\t氷", "ヒョウ\t氷\t多い", "ヒョウ\t氷\t1"])
    func malformed(text: String) {
        #expect(throws: ReadingShares.FormatError.invalid) { try ReadingShares(text: text) }
    }
}
