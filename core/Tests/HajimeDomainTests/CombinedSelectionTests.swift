import HajimeDomain
import Testing

@Suite("AI モデル・言語モデル・探索の点数を足して候補を並べる規則")
struct CombinedSelectionTests {
    private let weights = CombinedSelection.Weights(models: [1, 0.5], table: 0.1, search: 0.01, missing: 2)

    private func entry(_ main: Double?, _ other: Double?, table: Double = 0, search: Double? = 0) -> CombinedSelection.Entry {
        CombinedSelection.Entry(models: [main, other], table: table, search: search)
    }

    @Test("4 つの点数に重みをかけて足す")
    func weightedSum() {
        let totals = CombinedSelection.totals([entry(-2, -4, table: -10, search: -100)], weights: weights)
        // -2 + 0.5·(-4) + 0.1·(-10) + 0.01·(-100) = -6
        #expect(totals == [-6])
    }

    @Test("学習した重みの点数を足す．無い候補は，いちばん低い点数で埋める")
    func learnedScore() {
        let learnedWeights = CombinedSelection.Weights(models: [1], table: 0, search: 0, learned: 0.5, missing: -1)
        let entries = [CombinedSelection.Entry(models: [-2], table: 0, search: -10, learned: -4), CombinedSelection.Entry(models: [-3], table: 0, search: -20, learned: -8),
                       CombinedSelection.Entry(models: [-1], table: 0, search: nil)]
        // -2 - 2 = -4，-3 - 4 = -7，-1 - 4 - 1 = -6
        #expect(CombinedSelection.totals(entries, weights: learnedWeights) == [-4, -7, -6])
    }

    @Test("語をその読みで読む割合の点は，重みをかけずに足す")
    func readingShare() {
        let entries = [CombinedSelection.Entry(models: [-1, -1], table: 0, search: 0, readingShare: -7),
                       CombinedSelection.Entry(models: [-2, -2], table: 0, search: 0)]
        #expect(CombinedSelection.totals(entries, weights: weights) == [-8.5, -3])
        #expect(CombinedSelection.order(entries, weights: weights) == [1, 0])
    }

    @Test("学習した重みの 1 番目の漢字が多いときだけ，学習した重みの並びを使う")
    func gatedOrder() {
        let base = CombinedSelection.Weights(models: [1], table: 0, search: 0, missing: 0)
        let learned = CombinedSelection.Weights(models: [0], table: 0, search: 0, learned: 1, missing: 0)
        let entries = [CombinedSelection.Entry(models: [-1], table: 0, search: 0, learned: -5), CombinedSelection.Entry(models: [-2], table: 0, search: 0, learned: -1)]
        // 学習した重みの 1 番目は 2 番目の候補
        #expect(CombinedSelection.order(entries, texts: ["雨", "飴玉"], base: base, learned: learned) == [1, 0])
        #expect(CombinedSelection.order(entries, texts: ["雨", "あめ"], base: base, learned: learned) == [0, 1])
        #expect(CombinedSelection.order(entries, texts: ["雨", "雨"], base: base, learned: learned) == [0, 1])
        #expect(CombinedSelection.kanjiCount("飴玉をなめる") == 2)
    }

    @Test("1 つのモデルでは下でも，足した点数で上回れば先に並べる")
    func ordersByTotal() {
        // メインのモデルは 1 番目が上(-1 と -2)．もう一方のモデルと言語モデルは 2 番目が上
        let entries = [entry(-1, -8, table: -30), entry(-2, -2, table: -20)]
        #expect(CombinedSelection.order(entries, weights: weights) == [1, 0])
        // メインのモデルの点数だけなら入れ替わらない
        let mainOnly = CombinedSelection.Weights(models: [1, 0], table: 0, search: 0, missing: 0)
        #expect(CombinedSelection.order(entries, weights: mainOnly) == [0, 1])
    }

    @Test("探索の候補に無い表記は，探索の候補のいちばん低い値で埋め，決めた値を足す")
    func fillsMissingSearchValue() {
        let entries = [entry(-1, -1, search: nil), entry(-1, -1, search: -50), entry(-1, -1, search: -300)]
        let totals = CombinedSelection.totals(entries, weights: weights)
        // 埋める値は -300．-1 - 0.5 + 0.01·(-300) + 2 = -2.5
        #expect(totals == [-2.5, -2, -4.5])
    }

    @Test("探索の候補が 1 つも無ければ，探索の値は並びに効かない")
    func noSearchCandidates() {
        let entries = [entry(-3, -1, search: nil), entry(-1, -1, search: nil)]
        #expect(CombinedSelection.order(entries, weights: weights) == [1, 0])
    }

    @Test("どれかのモデルで採点できなかった候補と，点数が数でない候補は並べない")
    func skipsUnscored() {
        let entries = [entry(nil, -1), entry(-5, -5), entry(-1, nil), entry(-.infinity, -1), entry(-6, -6)]
        #expect(CombinedSelection.totals(entries, weights: weights).map { $0 == nil } == [true, false, true, true, false])
        #expect(CombinedSelection.order(entries, weights: weights) == [1, 4])
    }

    @Test("モデルの数は重みの数で決まる．モデルが 1 つなら，そのモデル・言語モデル・探索の点数を足す")
    func singleModel() {
        let single = CombinedSelection.Weights(models: [1], table: 0.1, search: 0.01, missing: 2)
        let entries = [CombinedSelection.Entry(models: [-2], table: -10, search: -100), CombinedSelection.Entry(models: [-1], table: -30, search: nil),
                       CombinedSelection.Entry(models: [nil], table: 0, search: 0)]
        // -2 - 1 - 1 = -4，-1 - 3 - 1 + 2 = -3
        #expect(CombinedSelection.totals(entries, weights: single) == [-4, -3, nil])
        #expect(CombinedSelection.order(entries, weights: single) == [1, 0])
        // 2 つ目のモデルの点数があっても，重みが 1 つなら使わない
        #expect(CombinedSelection.totals([entry(-2, -400, table: -10, search: -100)], weights: single) == [-4])
        // 重みの数より点数が少ない候補は並べない
        #expect(CombinedSelection.totals([CombinedSelection.Entry(models: [-2], table: 0, search: 0)], weights: weights) == [nil])
    }

    @Test("利用者が前に直した語を含む候補の点数は，重みをかけずに足す．点差が小さいときだけ順を替える")
    func addsPreference() {
        var near = [entry(-1, -1), entry(-1.2, -1)]
        #expect(CombinedSelection.order(near, weights: weights) == [0, 1])
        near[1].preference = 0.4
        #expect(CombinedSelection.order(near, weights: weights) == [1, 0])
        // 点差が大きければ替えない
        var far = [entry(-1, -1), entry(-3, -1)]
        far[1].preference = 0.4
        #expect(CombinedSelection.order(far, weights: weights) == [0, 1])
        let total = CombinedSelection.totals([CombinedSelection.Entry(models: [-2, -4], table: 0, search: 0, preference: 0.4)], weights: weights)[0] ?? 0
        #expect(abs(total + 3.6) < 1e-9)
    }

    @Test("点数が同じなら元の順を保つ")
    func keepsOrderOnTie() {
        let entries = [entry(-1, -1), entry(-1, -1), entry(-1, -1)]
        #expect(CombinedSelection.order(entries, weights: weights) == [0, 1, 2])
    }
}
