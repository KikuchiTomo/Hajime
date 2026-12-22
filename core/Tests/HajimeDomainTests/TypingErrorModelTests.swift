import Foundation
import HajimeDomain
import Testing

@Suite("打ち間違いが起きる確率")
struct TypingErrorModelTests {
    private let model = TypingErrorModel()

    private func ratio(_ typed: String, _ intended: String) -> Double {
        model.logRatio(typed: typed, intended: intended)
    }

    @Test("1 か所の誤りは，どの種類でも起きうる．隣のキーとの取り違えは，離れたキーより起きやすい")
    func singleSlips() {
        for (typed, intended) in [("tabemas", "tabemasu"), ("tabemasuu", "tabemasu"), ("tabrmasu", "tabemasu"), ("tabeamsu", "tabemasu")] {
            #expect(ratio(typed, intended).isFinite && ratio(typed, intended) < -3, "\(typed)")
        }
        #expect(ratio("tabrmasu", "tabemasu") > ratio("tabpmasu", "tabemasu"))
    }

    @Test("2 か所の誤りは 1 か所よりずっと起きにくい．離れていてもよい．3 か所以上の違いは打ち間違いとみなさない")
    func doubleSlips() {
        #expect(ratio("tabrmaau", "tabemasu").isFinite && ratio("tabrmaau", "tabemasu") < ratio("tabrmasu", "tabemasu") - 3)
        #expect(ratio("mousgunatuyasumidsu", "mousugunatuyasumidesu").isFinite)
        #expect(ratio("nomimasita", "tabemasu") == -.infinity)
    }

    @Test("母音・y・な行の前の「ん」を n 1 つで打つのは，ふつうの打ち忘れよりずっと多い．子音の前や，ほかのキーの打ち忘れには当てない", arguments: [
        ("kinyuu", "kinnyuu"), ("genin", "gennin"), ("zenin", "zennin"), ("konichiha", "konnnichiha"), ("honyakusuru", "honnyakusuru"),
    ])
    func singleNasal(typed: String, intended: String) {
        #expect(ratio(typed, intended) > ratio("tabmasu", "tabemasu") + 2)
        // 逆(n 1 つでよいところに nn と打つ)は，ふつうの余分な打鍵
        #expect(ratio(intended, typed) < ratio(typed, intended))
    }

    @Test("同じキーを続けて打つ回数の間違いは，何回足りなくても 1 つの誤り(こんにちは の nnn が n になる)")
    func shortenedRuns() {
        #expect(ratio("konichiha", "konnnichiha") > ratio("konichha", "konichiha"))
        // 違うキーが 2 つ抜けたのは 2 つの誤り
        #expect(ratio("konnchiha", "konnnichiha") < ratio("konichiha", "konnnichiha") - 3)
    }

    private func habit(_ typed: String, _ intended: String) -> SpellingHabits.Habit { model.habit(typedReading: typed, intendedReading: intended) }

    @Test("綴りの覚え違いは，同じ 1 字の打ち間違いより起きやすい．よくある読み違いは，文の中のどこにあっても見分ける", arguments: [
        ("みずらい", "みづらい"), ("こんにちわ", "こんにちは"), ("とうり", "とおり"), ("そうゆう", "そういう"), ("なんてゆったの", "なんていったの"), ("ふいんきがいい", "ふんいきがいい"),
        ("このしゅみれーしょんは", "このしみゅれーしょんは"),
    ])
    func habits(typed: String, intended: String) {
        #expect(log(habit(typed, intended).rate) > ratio("tabpmasu", "tabemasu"))
    }

    @Test("「づらい」は，ほかの語の「づ」より書き間違えやすい．当てはまる種類が無ければ 0")
    func habitKinds() {
        #expect(habit("みずらい", "みづらい").rate > habit("きずく", "きづく").rate)
        // 「ー」が続く「う」は伸ばす音ではなく，次の語の頭
        #expect(habit("このうーばーは", "このおーばーは").rate == 0)
        #expect(habit("たべます", "たべました").rate == 0)
        #expect(habit("たべます", "たべました").odds(gain: 20) == 0)
    }

    @Test("覚え違いの割合と点の差の積は，直した読みの確率そのものになる．わざとその綴りで書いた見込みを必ず残す")
    func habitOdds() {
        let kind = SpellingHabits.Habit(rate: 0.1)
        // 正しい綴りが 5 倍もっともらしければ，打った綴りの半分は覚え違いで書かれたもの
        #expect(abs(kind.odds(gain: log(5)) - 1) < 1e-9)
        #expect(kind.odds(gain: 100) < 1 / DefaultSettings.minimumHonestShare)
    }

    @Test("同じキーが続くところは，どれを余分に打っても同じ並びになるので，確率を足し合わせる")
    func repeatedKeys() {
        #expect(ratio("kaigiii", "kaigii") > ratio("kaigit", "kaigi"))
    }
}
