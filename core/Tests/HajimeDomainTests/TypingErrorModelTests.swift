import Foundation
import HajimeDomain
import Testing

@Suite("打ち間違いが起きる確率")
struct TypingErrorModelTests {
    private let model = TypingErrorModel()

    private func ratio(_ typed: String, _ intended: String) -> Double {
        model.logRatio(typed: typed, intended: intended, typedReading: KeyEditSearch.rawReading(of: typed), intendedReading: KeyEditSearch.rawReading(of: intended))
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

    @Test("同じキーを続けて打つ回数の間違いは，何回足りなくても 1 つの誤り(こんにちは の nnn が n になる)")
    func shortenedRuns() {
        #expect(ratio("konichiha", "konnnichiha") > ratio("konichha", "konichiha"))
        // 違うキーが 2 つ抜けたのは 2 つの誤り
        #expect(ratio("konnchiha", "konnnichiha") < ratio("konichiha", "konnnichiha") - 3)
    }

    @Test("綴りの覚え違いは，同じ 1 字の打ち間違いより起きやすい", arguments: [
        ("mizurai", "midurai"), ("konnnitiwa", "konnnitiha"), ("touri", "toori"), ("souyuu", "souiu"),
    ])
    func habits(typed: String, intended: String) {
        #expect(ratio(typed, intended) > ratio("tabpmasu", "tabemasu"))
    }

    @Test("同じキーが続くところは，どれを余分に打っても同じ並びになるので，確率を足し合わせる")
    func repeatedKeys() {
        #expect(ratio("kaigiii", "kaigii") > ratio("kaigit", "kaigi"))
    }
}
