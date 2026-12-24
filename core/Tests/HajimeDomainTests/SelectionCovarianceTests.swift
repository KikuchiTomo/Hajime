@testable import HajimeDomain
import Testing

@Suite("点を付ける部品を外したときの重み")
struct SelectionCovarianceTests {
    private func near(_ a: CombinedSelection.Weights, _ b: CombinedSelection.Weights, _ limit: Double = 0.001) -> Bool {
        let left = a.models + [a.table, a.search, a.learned, a.missing], right = b.models + [b.table, b.search, b.learned, b.missing]
        return left.count == right.count && zip(left, right).allSatisfy { abs($0 - $1) < limit }
    }

    @Test("すべてのモデルを使うときは，決めた重みのまま")
    func keepsAll() {
        #expect(DefaultSettings.combinedSelectionWeights.removing([], DefaultSettings.selectionCovariance) == DefaultSettings.combinedSelectionWeights)
    }

    @Test("外したモデルの点は，残りの点から見積もる(別の計算で求めた値と同じになる)")
    func dropsSecondModel() {
        let covariance = DefaultSettings.selectionCovariance
        #expect(near(DefaultSettings.combinedSelectionWeights.removing([.model(1)], covariance), .init(models: [0.7647], table: 0.0801, search: 0.0952, missing: 1.3227), 0.003))
        #expect(near(DefaultSettings.learnedSelectionWeights.removing([.model(1)], covariance), .init(models: [0.7045], table: 0.0292, search: 0, learned: 0.4915, missing: 1.1745), 0.003))
    }

    @Test("ほかの点から決まる点なら，外しても並びは変わらない")
    func exactWhenDependent() {
        // 2 つ目のモデルの点が，1 つ目の 2 倍と言語モデルの点の和のとき
        let covariance = SelectionCovariance(models: 2, values: [
            [4, 8, 0, 0, 0, 0],
            [8, 17, 1, 0, 0, 0],
            [0, 1, 1, 0, 0, 0],
            [0, 0, 0, 1, 0, 0],
            [0, 0, 0, 0, 1, 0],
            [0, 0, 0, 0, 0, 1],
        ])
        let weights = CombinedSelection.Weights(models: [0.5, 0.25], table: 0.3, search: 0.1, missing: -0.4)
        #expect(near(weights.removing([.model(1)], covariance), .init(models: [1], table: 0.55, search: 0.1, missing: -0.4), 1e-9))
    }

    @Test("どの点も，1 つだけでも，いくつまとめてでも外せる．残した点だけの重みになる")
    func dropsAnyTerm() {
        let covariance = DefaultSettings.selectionCovariance, all = DefaultSettings.learnedSelectionWeights
        let first = all.removing([.model(0)], covariance)
        #expect(first.models.count == 1 && first.models[0] > all.models[1])
        let words = all.removing([.table, .learned], covariance)
        #expect(words.models.count == 2 && words.table == 0 && words.learned == 0 && words.missing != 0)
        // AI を全部外すと，学習した点(文字の並びの統計も特徴に入っている)でほぼ決まる
        let none = all.removing([.model(0), .model(1)], covariance)
        #expect(none.models.isEmpty && none.learned > 1 && abs(none.table) < 0.05)
        #expect(all.removing([.search], covariance).missing == 0)
    }

    @Test("使っていない点は，外したあとも使わない")
    func keepsUnusedZero() {
        let weights = DefaultSettings.combinedSelectionWeights.removing([.model(1)], DefaultSettings.selectionCovariance)
        #expect(weights.learned == 0 && weights.models.count == 1)
    }
}
