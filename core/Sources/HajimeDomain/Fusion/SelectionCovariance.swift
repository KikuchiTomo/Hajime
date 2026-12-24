/// 候補の文に付く点どうしの関係(同じ読みの候補の中での，点の共分散)．
///
/// 点を付ける部品(AI モデル・言語モデル・探索)は，どれを外しても，残りがそのまま働くようにする．重みは，部品がすべてそろったときの 1 組だけを決めておき，
/// 外した部品の点は，残りの点から見積もる(点どうしの関係から決まる 1 次式)．部品の組ごとに重みを決め直さなくてよいので，モデルを足したり外したりしやすい．
/// 開発用の 8,191 文で，計算で出した重みは，組ごとに学び直した重みと同じくらいの正解になった(2026-12-24．ADR 0016)
public struct SelectionCovariance: Sendable, Equatable {
    /// モデルの数
    public let models: Int
    /// 対称な行列．並びは，モデル(重みと同じ順)・言語モデル(table)・探索の値(search)・学習した点(learned)・探索の候補に無い印(missing)
    public let values: [[Double]]

    public init(models: Int, values: [[Double]]) {
        self.models = models
        self.values = values
    }

    fileprivate func weights(_ vector: [Double]) -> CombinedSelection.Weights {
        .init(models: Array(vector[..<models]), table: vector[models], search: vector[models + 1], learned: vector[models + 2], missing: vector[models + 3])
    }
}

/// 足し合わせる点の 1 つ
public enum SelectionTerm: Hashable, Sendable {
    /// 重みの models の何番目か
    case model(Int)
    /// 言語モデル(文字の並びの統計)
    case table
    /// 探索の値(探索の候補に無い印も含む)
    case search
    /// 学習した重みの点
    case learned
}

extension CombinedSelection.Weights {
    /// removed の点を使わないときの重み．外した点は，残りの点から見積もる．使っていない点(重みが 0)は，外したあとも使わない．
    /// 結果の models は，残したモデルだけを元の順で並べたもの
    public func removing(_ removed: Set<SelectionTerm>, _ covariance: SelectionCovariance) -> CombinedSelection.Weights {
        let vector = models + [table, search, learned, missing]
        let terms = models.indices.map(SelectionTerm.model) + [.table, .search, .learned, .search]
        guard !removed.isDisjoint(with: terms), covariance.models == models.count, covariance.values.count == vector.count else { return self }
        let gone = vector.indices.filter { removed.contains(terms[$0]) && vector[$0] != 0 }
        let used = vector.indices.filter { !removed.contains(terms[$0]) && vector[$0] != 0 }
        // 残りの点の共分散 A と，外した点に重みをかけて足したものとの共分散 b から，A x = b を解く
        let matrix = used.map { row in used.map { covariance.values[row][$0] } }
        let moved = used.map { row in gone.reduce(0) { $0 + covariance.values[row][$1] * vector[$1] } }
        var result = [Double](repeating: 0, count: vector.count)
        for (index, value) in zip(used, Self.solve(matrix, moved)) { result[index] = vector[index] + value }
        var weights = covariance.weights(result)
        weights.models = models.indices.filter { !removed.contains(.model($0)) }.map { result[$0] }
        return weights
    }

    /// 対称で正の行列の連立方程式を解く(掃き出し法．大きさは 6 まで)
    private static func solve(_ matrix: [[Double]], _ right: [Double]) -> [Double] {
        var rows = zip(matrix, right).map { $0 + [$1] }
        for pivot in rows.indices {
            guard let best = rows.indices[pivot...].max(by: { abs(rows[$0][pivot]) < abs(rows[$1][pivot]) }), abs(rows[best][pivot]) > 1e-12 else { return right.map { _ in 0 } }
            rows.swapAt(pivot, best)
            for row in rows.indices where row != pivot {
                let share = rows[row][pivot] / rows[pivot][pivot]
                for column in pivot..<rows[row].count { rows[row][column] -= share * rows[pivot][column] }
            }
        }
        return rows.indices.map { rows[$0][rows.count] / rows[$0][$0] }
    }
}
