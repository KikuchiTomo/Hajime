import Foundation

/// 文がここで終わる見込みを混ぜて，1 番目の候補を決め直す規則．
///
/// 候補の点数は「続きがあるかもしれない文」の点で，文の終わりとのつながりは入っていない．そのため，続きがあればふつうの文(すぐに寝る)の途中の形が，
/// 終わった文(すぐにね)より上に来る．そこで，後ろに文末を付けた文の点数も求め，終わる見込み p で混ぜて比べる．
///   点 = log(p × exp(文末を付けた点) + (1 − p) × exp(付けない点))
/// 途中で確定する文(今日は)もあるので，p は 1 にしない
public enum SentenceEndMixture {
    /// 後ろに付ける文末
    public static let mark = "。"

    public static func mixed(_ open: Double, ended: Double, probability: Double) -> Double {
        let first = log(probability) + ended, second = log(1 - probability) + open
        let high = max(first, second)
        return high + log(exp(first - high) + exp(second - high))
    }

    /// 文末とのつながりの点(ending)だけが分かっているときの，混ぜて動く点
    public static func adjustment(ending: Double, probability: Double) -> Double {
        mixed(0, ended: ending, probability: probability)
    }

    /// 付けない点が 1 番目よりこの値を超えて低い候補は，混ぜても 1 番目を上回れないとみて比べない
    public static func span(probability: Double) -> Double {
        DefaultSettings.sentenceEndSlack - log(1 - probability)
    }

    /// 文末を足して意味のある読みの終わりか(かな)
    public static func canEnd(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { (0x3041...0x3096).contains($0.value) || (0x30A1...0x30FC).contains($0.value) }
    }

    /// 並び(ranking)の 1 番目を，混ぜた点で決め直す．
    /// 替えるのは，混ぜた点が上回り，文末を付けたことがその候補に有利にはたらいたときだけ(文末と関わりのない順は変えない)
    /// - Parameters:
    ///   - totals: 付けない点(番号は候補の番号)
    ///   - ended: 文末を付けた点．求めていない候補は nil
    ///   - bonuses: totals と ended の両方に入っている，候補ごとの加点．1 番目より大きい候補は，文末が有利にはたらかなくても替えてよい
    public static func reordered(_ ranking: [Int], totals: [Double?], ended: [Double?], bonuses: [Double]? = nil, probability: Double) -> [Int] {
        guard probability > 0, probability < 1, let first = ranking.first, let firstOpen = totals[first], let firstEnded = ended[first] else { return ranking }
        let current = mixed(firstOpen, ended: firstEnded, probability: probability)
        func isFavored(_ index: Int, gain: Double) -> Bool {
            gain > current - firstOpen || (bonuses.map { $0[index] > $0[first] } ?? false)
        }
        var best: (index: Int, score: Double)?
        for index in ranking.dropFirst() {
            guard let open = totals[index], let end = ended[index] else { continue }
            let score = mixed(open, ended: end, probability: probability)
            guard score > current, isFavored(index, gain: score - open), score > best?.score ?? -.infinity else { continue }
            best = (index, score)
        }
        guard let best else { return ranking }
        return [best.index] + ranking.filter { $0 != best.index }
    }
}
