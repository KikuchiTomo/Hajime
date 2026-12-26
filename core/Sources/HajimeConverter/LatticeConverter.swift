import Foundation
import HajimeDomain

/// 自作のかな漢字変換のエンジンの格子と最短経路．辞書(ConverterDictionary)は読むだけなので，同じ辞書を複数のセッションから同時に使える(鍵が要らない)．
///
/// 点はどれも「コスト(小さいほど良い)」で足す: 語のコスト + 品詞の接続のコスト(文頭・文末を含む)．
/// 辞書に無い字は，その字のままの 1 字の語(未知語)にして，格子がいつもつながるようにする．
public struct LatticeConverter: Sendable {
    public struct Settings: Sendable, Equatable {
        /// 文頭と文末の品詞の番号
        public var beginClass: Int
        public var endClass: Int
        /// 未知語(辞書に無い 1 字)の品詞とコスト
        public var unknownClass: Int
        public var unknownCost: Float

        /// 文節の決まりと意味の接続．nil なら意味の接続を足さない
        public var clauses: ClauseRules?

        public init(beginClass: Int, endClass: Int, unknownClass: Int, unknownCost: Float, clauses: ClauseRules? = nil) {
            self.beginClass = beginClass
            self.endClass = endClass
            self.unknownClass = unknownClass
            self.unknownCost = unknownCost
            self.clauses = clauses
        }
    }

    /// 文節の切れ目の決まり(一般の文法: 自立語で新しい文節が始まり，付属語と接尾語は前の文節に付き，接頭語のあとでは切れない)と，
    /// 文節どうしの意味のつながり．文節の意味の番号は，文節の中で最初に「意味なし」でない語の番号
    public struct ClauseRules: Sendable, Equatable {
        /// 前の文節に付く語(助詞・助動詞・記号)の左の品詞
        public var attachingClasses: [ClosedRange<Int>]
        /// 前の語に付く接尾語の左の品詞
        public var suffixClasses: [ClosedRange<Int>]
        /// 後ろの語に付く接頭語の右の品詞
        public var prefixClasses: [ClosedRange<Int>]
        /// 意味なしの番号(つながりのコストは 0)
        public var noMeaning: Int

        public init(attachingClasses: [ClosedRange<Int>], suffixClasses: [ClosedRange<Int>], prefixClasses: [ClosedRange<Int>], noMeaning: Int) {
            self.attachingClasses = attachingClasses
            self.suffixClasses = suffixClasses
            self.prefixClasses = prefixClasses
            self.noMeaning = noMeaning
        }

        func startsClause(leftClass: Int, after rightClass: Int?) -> Bool {
            guard let rightClass else { return true }
            if attachingClasses.contains(where: { $0.contains(leftClass) }) || suffixClasses.contains(where: { $0.contains(leftClass) }) { return false }
            return !prefixClasses.contains { $0.contains(rightClass) }
        }
    }

    /// 経路の語 1 つ
    public struct Word: Sendable, Equatable {
        public let surface: String
        /// 読みの中の位置(字)
        public let range: Range<Int>
        public let leftClass: Int
        public let rightClass: Int
        public let cost: Float
    }

    /// 1 つの経路
    public struct Path: Sendable, Equatable {
        public let words: [Word]
        public let cost: Float
        /// cost のうち，文節どうしの意味のつながりのコストの合計
        public var meaningCost: Float = 0
        public var text: String { words.map(\.surface).joined() }
    }

    private let dictionary: ConverterDictionary
    private let settings: Settings

    public init(dictionary: ConverterDictionary, settings: Settings) {
        self.dictionary = dictionary
        self.settings = settings
    }

    /// 格子の節．entry が nil なら未知語
    struct Node {
        let start: Int
        let end: Int
        let entry: Int?
        let leftClass: Int
        let rightClass: Int
        let cost: Float
        var meaning: Int = -1
    }

    /// 読み全体の最短の経路．読みが空なら nil
    public func bestPath(for reading: String) -> Path? {
        let scalars = Array(reading.unicodeScalars)
        guard !scalars.isEmpty else { return nil }
        let input = scalars.map { Self.katakanaUnit($0) }
        return dictionary.withView { view in
            let nodes = lattice(input, view: view)
            return best(nodes, scalars: scalars, length: input.count, view: view)
        }
    }

    /// 位置ごとに，そこから始まる節の一覧
    func lattice(_ input: [UInt16], view: ConverterDictionary.View) -> [[Node]] {
        var starting = [[Node]](repeating: [], count: input.count)
        for start in input.indices {
            for match in view.prefixMatches(input, from: start) {
                for entry in view.entries(ofReading: match.reading) {
                    starting[start].append(Node(start: start, end: start + match.length, entry: entry, leftClass: view.leftClass(entry),
                                                rightClass: view.rightClass(entry), cost: view.cost(entry), meaning: view.meaning(entry)))
                }
            }
            starting[start].append(Node(start: start, end: start + 1, entry: nil, leftClass: settings.unknownClass, rightClass: settings.unknownClass,
                                        cost: settings.unknownCost))
        }
        return starting
    }

    func best(_ starting: [[Node]], scalars: [Unicode.Scalar], length: Int, view: ConverterDictionary.View) -> Path? {
        // 位置ごとに，そこで終わる節(番号は flat の位置)と，そこまでの最小のコスト・前の節
        var flat: [Node] = []
        var total: [Float] = []
        var previous: [Int] = []
        var ending = [[Int]](repeating: [], count: length + 1)
        for start in 0..<length {
            let before = ending[start]
            if start > 0, before.isEmpty { continue }
            // 次の語の左の品詞ごとに，ここで終わる節からの最小を 1 回だけ求める
            var bestByLeft: [Int: (cost: Float, from: Int)] = [:]
            for node in starting[start] {
                let reached: (cost: Float, from: Int)
                if start == 0 {
                    reached = (view.connectionCost(settings.beginClass, node.leftClass), -1)
                } else if let known = bestByLeft[node.leftClass] {
                    reached = known
                } else {
                    var bestCost = Float.infinity
                    var bestFrom = -1
                    for index in before {
                        let cost = total[index] + view.connectionCost(flat[index].rightClass, node.leftClass)
                        if cost < bestCost {
                            bestCost = cost
                            bestFrom = index
                        }
                    }
                    reached = (bestCost, bestFrom)
                    bestByLeft[node.leftClass] = reached
                }
                guard reached.cost.isFinite || start == 0 else { continue }
                ending[node.end].append(flat.count)
                flat.append(node)
                total.append(reached.cost + node.cost)
                previous.append(reached.from)
            }
        }
        var bestCost = Float.infinity
        var bestIndex = -1
        for index in ending[length] {
            let cost = total[index] + view.connectionCost(flat[index].rightClass, settings.endClass)
            if cost < bestCost {
                bestCost = cost
                bestIndex = index
            }
        }
        guard bestIndex >= 0 else { return nil }
        var words: [Word] = []
        var cursor = bestIndex
        while cursor >= 0 {
            let node = flat[cursor]
            let surface = node.entry.map { view.surface($0) } ?? String(String.UnicodeScalarView(scalars[node.start..<node.end]))
            words.append(Word(surface: surface, range: node.start..<node.end, leftClass: node.leftClass, rightClass: node.rightClass, cost: node.cost))
            cursor = previous[cursor]
        }
        return Path(words: words.reversed(), cost: bestCost)
    }

    /// 探索のデータなどの点(scorer)を経路の中で足しながら，位置ごとに beamWidth 本までの経路を残して探す．よい順に beamWidth 個までの経路を返す(同じ表記は 1 つ)．
    /// 点は「コスト − 点」で足す．経路の終わりの数文字(scorer.historyCount 字)が同じで右の品詞も同じ経路は，コストの小さいものだけを残す
    /// - Parameter context: 入力位置の前の文字(文頭の経路の履歴の前に付ける)
    public func bestPaths(for reading: String, context: String = "", scorer: inout some PathScorer, beamWidth: Int) -> [Path] {
        let scalars = Array(reading.unicodeScalars)
        guard !scalars.isEmpty, beamWidth > 0 else { return [] }
        let input = scalars.map { Self.katakanaUnit($0) }
        let characters = Array(reading)
        let readingCharacters = characters.count == scalars.count ? characters : scalars.map { Character($0) }
        return dictionary.withView { view in
            let starting = lattice(input, view: view)
            return search(starting, scalars: scalars, characters: readingCharacters, context: context, scorer: &scorer, beamWidth: beamWidth, view: view)
        }
    }

    private struct Hypothesis {
        var cost: Float
        var rightClass: Int
        var history: ScalarHistory
        /// 経路の表記の字の数
        var length: Int
        /// この仮説の最後の語(Node)と，1 つ前の仮説の番号(文頭は −1)
        var node: Node?
        var back: Int
        var surface: String
        /// 1 つ前の文節の意味の番号と，いまの文節の意味の番号
        var lastMeaning: Int = -1
        var clauseMeaning: Int = -1
        var meaningCost: Float = 0
    }

    private struct BeamKey: Hashable {
        var rightClass: Int
        var history: ScalarHistory
        var whole: Bool
        var clauseMeaning: Int
    }

    private func search(_ starting: [[Node]], scalars: [Unicode.Scalar], characters: [Character], context: String, scorer: inout some PathScorer,
                        beamWidth: Int, view: ConverterDictionary.View) -> [Path] {
        let length = scalars.count
        let historyCount = scorer.historyCount
        var contextHistory = ScalarHistory()
        let contextScalars = Array(context.unicodeScalars.suffix(historyCount))
        for scalar in contextScalars { contextHistory.append(scalar) }
        let startsWithoutContext = contextScalars.isEmpty
        var all: [Hypothesis] = [Hypothesis(cost: 0, rightClass: settings.beginClass, history: contextHistory, length: 0, node: nil, back: -1, surface: "")]
        var atPosition = [[Int]](repeating: [], count: length + 1)
        atPosition[0] = [0]
        func prune(_ indices: [Int]) -> [Int] {
            var seen = Set<BeamKey>()
            var kept: [Int] = []
            for index in indices.sorted(by: { all[$0].cost < all[$1].cost }) {
                let hypothesis = all[index]
                let key = BeamKey(rightClass: hypothesis.rightClass, history: hypothesis.history, whole: hypothesis.length <= historyCount,
                                  clauseMeaning: hypothesis.clauseMeaning)
                guard seen.insert(key).inserted else { continue }
                kept.append(index)
                if kept.count == beamWidth { break }
            }
            return kept
        }
        for start in 0..<length {
            let kept = prune(atPosition[start])
            guard !kept.isEmpty else { continue }
            for node in starting[start] {
                let surface = node.entry.map { view.surface($0) } ?? String(String.UnicodeScalarView(scalars[node.start..<node.end]))
                let surfaceScalars = Array(surface.unicodeScalars)
                let wordScore = scorer.wordScore(of: surface, reading: characters, range: node.start..<node.end, leftClass: node.leftClass)
                for index in kept {
                    let previous = all[index]
                    let sequence = scorer.sequenceScore(of: surface, after: previous.history,
                                                        startsSentence: startsWithoutContext && previous.length <= historyCount)
                    var history = previous.history
                    for scalar in surfaceScalars { history.append(scalar) }
                    history.keep(last: historyCount)
                    var cost = previous.cost + view.connectionCost(previous.rightClass, node.leftClass) + node.cost - sequence - wordScore
                    var lastMeaning = previous.lastMeaning
                    var clauseMeaning = previous.clauseMeaning
                    var meaningCost = previous.meaningCost
                    if let rules = settings.clauses {
                        // 文節の意味の番号が決まったら，すぐに前の文節とのつながりのコストを足す(あとから変わらないので，探索の途中で持ち越すのは今の文節の番号だけで済む)
                        let meaning = node.meaning < 0 ? rules.noMeaning : node.meaning
                        if rules.startsClause(leftClass: node.leftClass, after: previous.node == nil ? nil : previous.rightClass) {
                            lastMeaning = previous.node == nil ? rules.noMeaning : previous.clauseMeaning
                            clauseMeaning = meaning
                            let added = view.meaningCost(lastMeaning, clauseMeaning, noMeaning: rules.noMeaning)
                            cost += added
                            meaningCost += added
                        } else if clauseMeaning == rules.noMeaning, meaning != rules.noMeaning {
                            clauseMeaning = meaning
                            let added = view.meaningCost(lastMeaning, clauseMeaning, noMeaning: rules.noMeaning)
                            cost += added
                            meaningCost += added
                        }
                    }
                    atPosition[node.end].append(all.count)
                    all.append(Hypothesis(cost: cost, rightClass: node.rightClass, history: history, length: previous.length + surfaceScalars.count,
                                          node: node, back: index, surface: surface, lastMeaning: lastMeaning, clauseMeaning: clauseMeaning,
                                          meaningCost: meaningCost))
                }
            }
        }
        // 文末: 接続のコストと文の終わりの点を足して並べ，同じ表記は 1 つにする
        var finals: [(cost: Float, index: Int)] = prune(atPosition[length]).map { index in
            let hypothesis = all[index]
            let end = scorer.sequenceScore(of: nil, after: hypothesis.history, startsSentence: startsWithoutContext && hypothesis.length <= historyCount)
            return (hypothesis.cost + view.connectionCost(hypothesis.rightClass, settings.endClass) - end, index)
        }
        finals.sort { $0.cost < $1.cost }
        var paths: [Path] = []
        var texts = Set<String>()
        for final in finals {
            var words: [Word] = []
            var cursor = final.index
            while cursor > 0, let node = all[cursor].node {
                words.append(Word(surface: all[cursor].surface, range: node.start..<node.end, leftClass: node.leftClass, rightClass: node.rightClass,
                                  cost: node.cost))
                cursor = all[cursor].back
            }
            let path = Path(words: words.reversed(), cost: final.cost, meaningCost: all[final.index].meaningCost)
            guard texts.insert(path.text).inserted else { continue }
            paths.append(path)
        }
        return paths
    }

    /// ひらがな(ぁ〜ゖ，ゝゞ)をカタカナの UTF-16 にする．それ以外はそのまま(BMP の外は U+FFFD)
    static func katakanaUnit(_ scalar: Unicode.Scalar) -> UInt16 {
        let value = scalar.value
        if (0x3041...0x3096).contains(value) || value == 0x309D || value == 0x309E { return UInt16(value + 0x60) }
        return value <= 0xFFFF ? UInt16(value) : 0xFFFD
    }
}
