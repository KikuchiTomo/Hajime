@testable import HajimeEngine
import KanaKanjiConverterModule
import Testing

/// 打っている途中の速い変換の，読みの変わっていない先頭を，前に求めた AI の変換の文にそろえる(ShownContinuity)
@Suite("打っている途中の文の前の部分を書き戻さない")
struct ShownContinuityTests {
    /// (表記，読み)の語をつないだ候補．エンジンの語の読みはカタカナ
    private static func sentence(_ words: [(String, String)]) -> Candidate {
        let data = words.map { DicdataElement(word: $0.0, ruby: $0.1, cid: 1285, mid: 501, value: -10) }
        return Candidate(text: words.map(\.0).joined(), value: -10, composingCount: .surfaceCount(words.reduce(0) { $0 + $1.1.count }), lastMid: 501, data: data)
    }

    private static let refined = ShownContinuity(reading: "えきについてさんぽした", candidate: sentence([("駅", "エキ"), ("に", "ニ"), ("着いて", "ツイテ"), ("散歩した", "サンポシタ")]))

    @Test("打ち足した末尾だけを速い変換の文にし，前の部分は AI の書き方のまま残す")
    func keepsRefinedPrefix() {
        let typed = Self.sentence([("駅", "エキ"), ("に", "ニ"), ("ついて", "ツイテ"), ("さんぽ", "サンポ"), ("した", "シタ"), ("後", "アト")])
        let result = Self.refined.continued(typed, reading: "えきについてさんぽしたあと")
        #expect(result?.text == "駅に着いて散歩した後")
        #expect(result?.data.map(\.word) == ["駅", "に", "着いて", "散歩した", "後"])
    }

    @Test("語が続きの読みとつながって切れ目が変わったら，その語から後ろは速い変換の文にする")
    func replacesFromChangedBoundary() {
        let typed = Self.sentence([("駅", "エキ"), ("に", "ニ"), ("ついて", "ツイテ"), ("散歩", "サンポ"), ("した道", "シタミチ")])
        #expect(Self.refined.continued(typed, reading: "えきについてさんぽしたみち")?.text == "駅に着いて散歩した道")
    }

    @Test("途中の読みを変えたら，その位置より後ろはそろえない")
    func stopsAtEditedReading() {
        let shorter = Self.sentence([("駅", "エキ"), ("に", "ニ"), ("ついて", "ツイテ"), ("さん", "サン")])
        #expect(Self.refined.continued(shorter, reading: "えきについてさん")?.text == "駅に着いてさん")
        let edited = Self.sentence([("駅", "エキ"), ("に", "ニ"), ("つい", "ツイ"), ("た", "タ")])
        #expect(Self.refined.continued(edited, reading: "えきについた") == nil)
        #expect(Self.refined.continued(Self.sentence([("海", "ウミ")]), reading: "うみ") == nil)
    }

    @Test("同じ文なら何もしない．語の並びが文や読みと合わない候補にも使わない")
    func leavesOthers() {
        #expect(Self.refined.continued(Self.refined.candidate, reading: Self.refined.reading) == nil)
        var symbol = Self.sentence([("ついて", "ツイテ")])
        symbol.text = "★"
        #expect(Self.refined.continued(symbol, reading: "ついて") == nil)
        #expect(ShownContinuity(reading: "えきに", candidate: Self.sentence([("駅", "エキ")])).continued(Self.sentence([("えき", "エキ"), ("に", "ニ")]), reading: "えきに") == nil)
    }

    @Test("速い変換が後ろの語とつないで 1 語にしても，前の部分が前のキーから変わっていなければ書き戻さない")
    func splitsJoinedWord() {
        let warm = ShownContinuity(reading: "みせであたたかい", candidate: Self.sentence([("店", "ミセ"), ("で", "デ"), ("温かい", "アタタカイ")]))
        let joined = Self.sentence([("店", "ミセ"), ("で", "デ"), ("暖かいそば", "アタタカイソバ")])
        let result = warm.continued(joined, reading: "みせであたたかいそば", typed: { $0 == 8 ? "店で暖かい" : nil })
        #expect(result?.text == "店で温かいそば")
        #expect(result?.data.map(\.ruby) == ["ミセ", "デ", "アタタカイ", "ソバ"])
        #expect(result?.isLearningTarget == false)
        // 打ちかけの字が付いた文が届いたあとでも同じ
        let started = ShownContinuity(reading: "みせであたたかいそ", candidate: Self.sentence([("店", "ミセ"), ("で", "デ"), ("温かい", "アタタカイ"), ("そ", "ソ")]))
        #expect(started.continued(joined, reading: "みせであたたかいそば", typed: { $0 == 8 ? "店で暖かい" : nil })?.text == "店で温かいそば")
        // 速い変換も書き方を変えたなら，読みの続きで語が変わったということなので，速い変換の文にする
        #expect(warm.continued(joined, reading: "みせであたたかいそば", typed: { $0 == 8 ? "店であたたかい" : nil }) == nil)
        // AI の文が続きの字まで見て切った所なら，短い語でも分ける
        let after = ShownContinuity(reading: "おくったあとであ", candidate: Self.sentence([("送った", "オクッタ"), ("後", "アト"), ("であ", "デア")]))
        let typedAfter = Self.sentence([("送った", "オクッタ"), ("あとで", "アトデ"), ("明日", "アシタ")])
        #expect(after.continued(typedAfter, reading: "おくったあとであした", typed: { $0 == 6 ? "送ったあと" : nil })?.text == "送った後で明日")
        // 短い語は，続きを打つと別の語になる
        let three = ShownContinuity(reading: "さん", candidate: Self.sentence([("三", "サン")]))
        #expect(three.continued(Self.sentence([("さんぽ", "サンポ")]), reading: "さんぽ", typed: { _ in "さん" }) == nil)
    }

    @Test("AI の変換が遠く前の書き方を変えたときは，続けて 2 回同じになるまで変えず，元に戻さない．末尾の近くはすぐ変える")
    func confirmsDistantRewrite() {
        func text(_ after: String, _ tail: [(String, String)]) -> Candidate {
            Self.sentence([("散歩した", "サンポシタ"), (after, "アト"), ("で", "デ"), ("お寺", "オテラ"), ("を", "ヲ"), ("いくつか", "イクツカ")] + tail)
        }
        let base = "さんぽしたあとでおてらをいくつか"
        let shown = ShownContinuity(reading: base, candidate: text("後", []))
        let once = text("あと", [("回って", "マワッテ")])
        let first = shown.received(once, reading: base + "まわって", latest: shown)
        #expect(first.candidate.text == "散歩した後でお寺をいくつか回って")
        let changed = ShownContinuity(reading: base + "まわって", candidate: once)
        let twice = text("あと", [("回って", "マワッテ"), ("い", "イ")])
        let second = first.received(twice, reading: base + "まわってい", latest: changed)
        #expect(second.candidate == twice)
        // 一度変えた所は，続けて 2 回でも元に戻さない
        let back = text("後", [("回って", "マワッテ"), ("いた", "イタ")])
        let latest = ShownContinuity(reading: base + "まわっていた", candidate: back)
        #expect(second.received(back, reading: base + "まわっていた", latest: latest).candidate.text == "散歩したあとでお寺をいくつか回っていた")
        // 末尾の近くは 1 回で変える
        let paper = ShownContinuity(reading: "かみを", candidate: Self.sentence([("紙", "カミ"), ("を", "ヲ")]))
        #expect(paper.received(Self.sentence([("髪", "カミ"), ("を", "ヲ"), ("切る", "キル")]), reading: "かみをきる", latest: paper).candidate.text == "髪を切る")
    }
}
