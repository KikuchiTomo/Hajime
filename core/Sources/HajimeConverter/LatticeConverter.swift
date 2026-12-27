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
        /// 読みの同じ区間に置く語の数の上限(語のコストの小さい順．同じ表記・同じ品詞の語は 1 つ)．大きすぎると探索が遅くなる
        public var maximumWordsPerSpan: Int
        /// 位置ごとに，いちばんよい状態からこのコストの差までの状態だけを先に進める．さらに多くてもこの数まで(よい順)
        public var stateCostMargin: Float = .infinity
        public var maximumStatesPerPosition: Int = .max
        /// 文の終わりにも品詞の接続のコストを足すか(足さなければ，続きを打つ途中の読みとして扱う)
        public var addsEndConnection = true
        /// 経路に使う辞書の語のコストの上限．表記の字の数で割った wordCostLengthAllowance だけ上限を下げる(短い語ほど厳しい)．
        /// 上限を超える語は経路に入れない(頭の語の一覧には残す)．辞書に無い 1 字の語(unknownCost)は上限によらず置く
        public var wordCostLimit: Float = .infinity
        public var wordCostLengthAllowance: Float = 0
        /// コストの上限を，記号だけで書く語(文字も数字も含まない表記)にだけかけるか．辞書の記号の言い換え(「。」の「…」)が
        /// 文の候補の枠を取らないようにし，めずらしい固有名詞は残す
        public var limitsSymbolWordsOnly = false
        /// 状態ごとに持ち回る経路のうち，表記が同じもの(語の区切りや品詞だけが違う)を 1 本にするか．
        /// しないと，長い文では表記の同じ経路が枠を埋め，文の候補が 1 つか 2 つになる
        public var keepsDistinctTexts = false

        /// 文節の決まりと意味の接続．nil なら意味の接続を足さない
        public var clauses: ClauseRules?

        public init(beginClass: Int, endClass: Int, unknownClass: Int, unknownCost: Float, maximumWordsPerSpan: Int = .max, clauses: ClauseRules? = nil) {
            self.beginClass = beginClass
            self.endClass = endClass
            self.unknownClass = unknownClass
            self.unknownCost = unknownCost
            self.maximumWordsPerSpan = maximumWordsPerSpan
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
        /// 意味の番号(無ければ -1)
        public var meaning: Int = -1
        /// 経路の頭からこの語までのコスト(接続・点を含む)
        public var total: Float = 0
        /// 辞書の外から足した語の種類(学習した語・ユーザー辞書の語)．辞書の語なら nil
        public var extraKind: ExtraWord.Kind?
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
    /// 調べるときだけ，格子と状態の数を出す
    public var debugCounts = false

    public init(dictionary: ConverterDictionary, settings: Settings) {
        self.dictionary = dictionary
        self.settings = settings
    }

    private struct SpanWord: Hashable {
        var surface: String
        var leftClass: Int
        var rightClass: Int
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
        /// 辞書の外から足した語の表記と種類(辞書の語と，辞書に無い 1 字の語では nil)
        var extra: (surface: String, kind: ExtraWord.Kind)?
    }

    /// 読み全体の最短の経路．読みが空なら nil
    public func bestPath(for reading: String, extra: ExtraWords = .empty) -> Path? {
        let scalars = Array(reading.unicodeScalars)
        guard !scalars.isEmpty else { return nil }
        let input = scalars.map { Self.katakanaUnit($0) }
        return dictionary.withView { view in
            let nodes = lattice(input, view: view, extra: extra)
            return best(nodes, scalars: scalars, length: input.count, view: view)
        }
    }

    /// 位置ごとに，そこから始まる節の一覧
    func lattice(_ input: [UInt16], view: ConverterDictionary.View, extra: ExtraWords = .empty) -> [[Node]] {
        var starting = [[Node]](repeating: [], count: input.count)
        for start in input.indices {
            for match in view.prefixMatches(input, from: start) {
                // 語は読みごとにコストの小さい順に並んでいる
                var placed = 0
                var seen = Set<SpanWord>()
                for entry in view.entries(ofReading: match.reading) {
                    guard placed < settings.maximumWordsPerSpan else { break }
                    if settings.wordCostLimit.isFinite {
                        let surface = view.surface(entry)
                        let count = surface.count
                        let limited = !settings.limitsSymbolWordsOnly
                            || !surface.unicodeScalars.contains { $0.properties.isAlphabetic || $0.properties.numericType != nil }
                        guard count > 0, !limited || view.cost(entry) <= settings.wordCostLimit - settings.wordCostLengthAllowance / Float(count) else { continue }
                    }
                    guard seen.insert(SpanWord(surface: view.surface(entry), leftClass: view.leftClass(entry), rightClass: view.rightClass(entry))).inserted else { continue }
                    starting[start].append(Node(start: start, end: start + match.length, entry: entry, leftClass: view.leftClass(entry),
                                                rightClass: view.rightClass(entry), cost: view.cost(entry), meaning: view.meaning(entry)))
                    placed += 1
                }
            }
            // 学習した語とユーザー辞書の語は，区間ごとの語の数の上限とコストの上限によらず置く
            for match in extra.matches(input, from: start) {
                for word in match.words {
                    starting[start].append(Node(start: start, end: start + match.length, entry: nil, leftClass: word.leftClass, rightClass: word.rightClass,
                                                cost: -word.value, meaning: word.meaning, extra: (word.surface, word.kind)))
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
            let cost = total[index] + (settings.addsEndConnection ? view.connectionCost(flat[index].rightClass, settings.endClass) : 0)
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
            let surface = node.extra?.surface ?? node.entry.map { view.surface($0) } ?? String(String.UnicodeScalarView(scalars[node.start..<node.end]))
            words.append(Word(surface: surface, range: node.start..<node.end, leftClass: node.leftClass, rightClass: node.rightClass, cost: node.cost,
                              meaning: node.meaning, total: total[cursor], extraKind: node.extra?.kind))
            cursor = previous[cursor]
        }
        return Path(words: words.reversed(), cost: bestCost)
    }

    /// 探索のデータなどの点(scorer)を経路の中で足しながら探し，よい順に count 個までの経路を返す(同じ表記は 1 つ)．点は「コスト − 点」で足す．
    ///
    /// 探索は「状態」(右の品詞・経路の終わりの数文字・文節の意味の番号)ごとにまとめて進める．同じ状態の経路は，このあと足すコストがどれも同じなので，
    /// 計算は状態ごとに 1 回で済む．同じ状態にまとまった経路のうち，よいものから variants 本までを「別の言い方」として持ち回り，最後に候補として出す
    /// (終わりの数文字が同じでも文の頭が違う候補を，文全体を見る並べ直しで比べられるようにするため)．格子の語ごとに状態を beamWidth 個まで残す
    /// - Parameter context: 入力位置の前の文字(文頭の経路の履歴の前に付ける)
    public func bestPaths(for reading: String, context: String = "", scorer: inout some PathScorer, beamWidth: Int, variants: Int = 16,
                          count: Int = 16, extra: ExtraWords = .empty) -> [Path] {
        let scalars = Array(reading.unicodeScalars)
        guard !scalars.isEmpty, beamWidth > 0, variants > 0, count > 0 else { return [] }
        let input = scalars.map { Self.katakanaUnit($0) }
        let characters = Array(reading)
        let readingCharacters = characters.count == scalars.count ? characters : scalars.map { Character($0) }
        return dictionary.withView { view in
            let clock = ContinuousClock()
            let began = clock.now
            let starting = lattice(input, view: view, extra: extra)
            let built = clock.now
            let paths = search(starting, scalars: scalars, characters: readingCharacters, context: context, scorer: &scorer,
                               limits: (beamWidth, variants, count), view: view)
            if debugCounts { print("    時間: 格子 \(built - began)，探索 \(clock.now - built)") }
            return paths
        }
    }

    /// 探索の状態．このあと足すコストは，この中の値だけで決まる
    private struct State {
        var rightClass: Int
        var history: ScalarHistory
        /// 経路の表記の字の数(履歴が文頭からの全部かを決める)
        var length: Int
        /// 1 つ前の文節の意味の番号と，いまの文節の意味の番号
        var lastMeaning: Int
        var clauseMeaning: Int
        /// この状態に着いた語(文頭は nil)と，その表記
        var node: Node?
        var surface: String
        /// この状態にまとまった経路(Variant の番号 firstVariant から variantCount 本．コストの小さい順に続けて置く)
        var firstVariant: Int
        var variantCount: Int
    }

    /// 1 本の経路．最後の語は state の語で，その前は back の経路
    private struct Variant {
        var cost: Float
        var meaningCost: Float
        var state: Int
        var back: Int
        /// 頭からの表記の字の値(FNV-1a)．語の区切りによらず，表記が同じなら同じ値
        var textHash: UInt64 = LatticeConverter.textHashStart
    }

    static let textHashStart: UInt64 = 0xcbf2_9ce4_8422_2325

    /// 表記の字の値の続き(FNV-1a)
    static func textHash(_ hash: UInt64, appending scalars: [Unicode.Scalar]) -> UInt64 {
        var value = hash
        for scalar in scalars {
            value ^= UInt64(scalar.value)
            value = value &* 0x0000_0100_0000_01b3
        }
        return value
    }

    private struct StateKey: Hashable {
        var rightClass: Int
        var history: ScalarHistory
        var whole: Bool
        var lastMeaning: Int
        var clauseMeaning: Int
    }

    private func key(_ state: State, historyCount: Int) -> StateKey {
        StateKey(rightClass: state.rightClass, history: state.history, whole: state.length <= historyCount, lastMeaning: state.lastMeaning,
                 clauseMeaning: state.clauseMeaning)
    }

    private func search(_ starting: [[Node]], scalars: [Unicode.Scalar], characters: [Character], context: String, scorer: inout some PathScorer,
                        limits: (states: Int, variants: Int, count: Int), view: ConverterDictionary.View) -> [Path] {
        let length = scalars.count
        let historyCount = scorer.historyCount
        var contextHistory = ScalarHistory()
        let contextScalars = Array(context.unicodeScalars.suffix(historyCount))
        for scalar in contextScalars { contextHistory.append(scalar) }
        let startsWithoutContext = contextScalars.isEmpty
        let noMeaning = settings.clauses?.noMeaning ?? -1
        var states = [State(rightClass: settings.beginClass, history: contextHistory, length: 0, lastMeaning: noMeaning, clauseMeaning: noMeaning,
                            node: nil, surface: "", firstVariant: 0, variantCount: 1)]
        var variants = [Variant(cost: 0, meaningCost: 0, state: 0, back: -1)]
        var atPosition = [[Int]](repeating: [], count: length + 1)
        atPosition[0] = [0]
        // 経路を小さい順に取り出すときの，まとまる前の状態ごとの並び(次に見る経路・終わり・足すコスト・足す意味のコスト)．使い回して確保を減らす
        var lanes: [(next: Int, end: Int, delta: Float, meaning: Float)] = []
        for start in 0..<length {
            guard !atPosition[start].isEmpty else { continue }
            // この位置で終わる状態を，同じ状態どうしまとめる(このあと足すコストが同じなので，計算は 1 回で済む)
            var groupIndex: [StateKey: Int] = [:]
            var groups: [[Int]] = []
            for index in atPosition[start] {
                let stateKey = key(states[index], historyCount: historyCount)
                if let found = groupIndex[stateKey] { groups[found].append(index) } else { groupIndex[stateKey] = groups.count; groups.append([index]) }
            }
            // まとめた状態ごとの，いちばんよい経路のコスト．よいほうから，差と数の上限の中の状態だけを先に進める
            var groupBest = groups.map { group in
                group.compactMap { states[$0].variantCount > 0 ? variants[states[$0].firstVariant].cost : nil }.min() ?? .infinity
            }
            if let bestCost = groupBest.min(), groups.count > 1 {
                let order = groupBest.indices.sorted { groupBest[$0] < groupBest[$1] }
                let chosen = order.prefix(settings.maximumStatesPerPosition).filter { groupBest[$0] <= bestCost + settings.stateCostMargin }
                groups = chosen.map { groups[$0] }
                groupBest = chosen.map { groupBest[$0] }
            }
            for node in starting[start] {
                let surface = node.extra?.surface ?? node.entry.map { view.surface($0) } ?? String(String.UnicodeScalarView(scalars[node.start..<node.end]))
                let surfaceScalars = Array(surface.unicodeScalars)
                let wordScore = scorer.wordScore(of: surface, reading: characters, range: node.start..<node.end, leftClass: node.leftClass)
                // 次の状態ごとに，まとまる前の状態(groups の番号)と足すコストを集める．経路の一覧は残す状態の分だけ，あとで作る
                var nextIndex: [StateKey: Int] = [:]
                var nexts: [(state: State, sources: [(group: Int, delta: Float, meaning: Float)], best: Float)] = []
                var sequenceByHistory: [ScalarHistory: Float] = [:]
                for (groupNumber, group) in groups.enumerated() {
                    let previous = states[group[0]]
                    let startsSentence = startsWithoutContext && previous.length <= historyCount
                    let sequence: Float
                    if !startsSentence, let known = sequenceByHistory[previous.history] {
                        sequence = known
                    } else {
                        sequence = scorer.sequenceScore(of: surface, after: previous.history, startsSentence: startsSentence)
                        if !startsSentence { sequenceByHistory[previous.history] = sequence }
                    }
                    var history = previous.history
                    for scalar in surfaceScalars { history.append(scalar) }
                    history.keep(last: historyCount)
                    var delta = view.connectionCost(previous.rightClass, node.leftClass) + node.cost - sequence - wordScore
                    var lastMeaning = previous.lastMeaning
                    var clauseMeaning = previous.clauseMeaning
                    var meaningDelta: Float = 0
                    if let rules = settings.clauses {
                        // 文節の意味の番号が決まったら，すぐに前の文節とのつながりのコストを足す(あとから変わらない)
                        let meaning = node.meaning < 0 ? rules.noMeaning : node.meaning
                        if rules.startsClause(leftClass: node.leftClass, after: previous.node == nil ? nil : previous.rightClass) {
                            lastMeaning = previous.node == nil ? rules.noMeaning : previous.clauseMeaning
                            clauseMeaning = meaning
                            meaningDelta = view.meaningCost(lastMeaning, clauseMeaning, noMeaning: rules.noMeaning)
                        } else if clauseMeaning == rules.noMeaning, meaning != rules.noMeaning {
                            clauseMeaning = meaning
                            meaningDelta = view.meaningCost(lastMeaning, clauseMeaning, noMeaning: rules.noMeaning)
                        }
                    }
                    delta += meaningDelta
                    let nextKey = StateKey(rightClass: node.rightClass, history: history, whole: previous.length + surfaceScalars.count <= historyCount,
                                           lastMeaning: lastMeaning, clauseMeaning: clauseMeaning)
                    let best = groupBest[groupNumber] + delta
                    if let found = nextIndex[nextKey] {
                        nexts[found].sources.append((groupNumber, delta, meaningDelta))
                        nexts[found].best = min(nexts[found].best, best)
                    } else {
                        nextIndex[nextKey] = nexts.count
                        let next = State(rightClass: node.rightClass, history: history, length: previous.length + surfaceScalars.count, lastMeaning: lastMeaning,
                                         clauseMeaning: clauseMeaning, node: node, surface: surface, firstVariant: 0, variantCount: 0)
                        nexts.append((next, [(groupNumber, delta, meaningDelta)], best))
                    }
                }
                // 語ごとに，よい状態を limits.states 個まで残し，状態ごとに経路を limits.variants 本まで持ち回る
                let kept = nexts.indices.sorted { nexts[$0].best < nexts[$1].best }.prefix(limits.states)
                for index in kept {
                    let next = nexts[index]
                    // まとまる前の状態ごとの経路はコストの小さい順に並んでいるので，先頭どうしを比べて小さい順に limits.variants 本まで取る
                    // (同じコストなら前の並びのものを先に取る．全部を集めて安定に並べ替えたときと同じ順になる)
                    lanes.removeAll(keepingCapacity: true)
                    for source in next.sources {
                        for member in groups[source.group] where states[member].variantCount > 0 {
                            let first = states[member].firstVariant
                            lanes.append((first, first + states[member].variantCount, source.delta, source.meaning))
                        }
                    }
                    let stateIndex = states.count
                    var state = next.state
                    state.firstVariant = variants.count
                    // 表記が同じ経路(語の区切りや品詞だけが違う)は，いちばんよい 1 本だけを持ち回る(枠を表記の違う経路に回す)
                    var takenTexts: [UInt64] = []
                    while state.variantCount < limits.variants {
                        var chosen = -1
                        var chosenCost = Float.infinity
                        for (lane, item) in lanes.enumerated() where item.next < item.end {
                            let cost = variants[item.next].cost + item.delta
                            if chosen < 0 || cost < chosenCost {
                                chosen = lane
                                chosenCost = cost
                            }
                        }
                        guard chosen >= 0 else { break }
                        let from = lanes[chosen].next
                        lanes[chosen].next += 1
                        let textHash = Self.textHash(variants[from].textHash, appending: surfaceScalars)
                        if settings.keepsDistinctTexts {
                            if takenTexts.contains(textHash) { continue }
                            takenTexts.append(textHash)
                        }
                        variants.append(Variant(cost: chosenCost, meaningCost: variants[from].meaningCost + lanes[chosen].meaning, state: stateIndex, back: from,
                                                textHash: textHash))
                        state.variantCount += 1
                    }
                    states.append(state)
                    atPosition[node.end].append(stateIndex)
                }
            }
        }
        if debugCounts {
            print("    格子の語 \(starting.reduce(0) { $0 + $1.count })，状態 \(states.count)，経路 \(variants.count)")
        }
        // 文末: 接続のコストと文の終わりの点を足し，経路をよい順に並べ，同じ表記は 1 つにする
        var finals: [(cost: Float, variant: Int)] = []
        for index in atPosition[length] {
            let state = states[index]
            let end = scorer.sequenceScore(of: nil, after: state.history, startsSentence: startsWithoutContext && state.length <= historyCount)
            let endCost = (settings.addsEndConnection ? view.connectionCost(state.rightClass, settings.endClass) : 0) - end
            for variant in state.firstVariant..<(state.firstVariant + state.variantCount) { finals.append((variants[variant].cost + endCost, variant)) }
        }
        finals.sort { $0.cost < $1.cost }
        var paths: [Path] = []
        var texts = Set<String>()
        for final in finals {
            var words: [Word] = []
            var cursor = final.variant
            while cursor > 0 {
                let state = states[variants[cursor].state]
                guard let node = state.node else { break }
                words.append(Word(surface: state.surface, range: node.start..<node.end, leftClass: node.leftClass, rightClass: node.rightClass, cost: node.cost,
                                  meaning: node.meaning, total: variants[cursor].cost, extraKind: node.extra?.kind))
                cursor = variants[cursor].back
            }
            let path = Path(words: words.reversed(), cost: final.cost, meaningCost: variants[final.variant].meaningCost)
            guard texts.insert(path.text).inserted else { continue }
            paths.append(path)
            if paths.count == limits.count { break }
        }
        return paths
    }

    /// 読みの頭から始まる辞書の語をすべて(区間ごとの語の数の上限をかけない)．読みの長い順に，同じ読みの中はコストの小さい順
    public func wordsFromStart(of reading: String, extra: ExtraWords = .empty) -> [Word] {
        let scalars = Array(reading.unicodeScalars)
        guard !scalars.isEmpty else { return [] }
        let input = scalars.map { Self.katakanaUnit($0) }
        let added = extra.matches(input, from: 0).flatMap { match in
            match.words.map { word in
                Word(surface: word.surface, range: 0..<match.length, leftClass: word.leftClass, rightClass: word.rightClass, cost: -word.value,
                     meaning: word.meaning, total: -word.value, extraKind: word.kind)
            }
        }
        return added + dictionary.withView { view in
            view.prefixMatches(input, from: 0).sorted { $0.length > $1.length }.flatMap { match in
                view.entries(ofReading: match.reading).map { entry in
                    Word(surface: view.surface(entry), range: 0..<match.length, leftClass: view.leftClass(entry), rightClass: view.rightClass(entry),
                         cost: view.cost(entry), meaning: view.meaning(entry), total: view.cost(entry))
                }
            }
        }
    }

    /// 表記を読みにそろえた経路(つないだ語の表記が text に，読みが reading になる経路のうち，辞書のコストと接続のコストがいちばん小さいもの)．
    /// 辞書に無い字は，読みの字と表記の字が同じとき(かなのまま)だけ 1 字の語にする．そろえられなければ nil
    public func alignedPath(text: String, reading: String, extra: ExtraWords = .empty) -> Path? {
        let scalars = Array(reading.unicodeScalars)
        let written = Array(text.unicodeScalars)
        guard !scalars.isEmpty, !written.isEmpty else { return nil }
        let input = scalars.map { Self.katakanaUnit($0) }
        return dictionary.withView { view in
            let starting = lattice(input, view: view, extra: extra)
            // 状態: (読みの位置, 表記の位置) で終わる語．語ごとに頭からの最小のコストと，1 つ前の語を持つ
            struct Reached { var node: Node; var surface: [Unicode.Scalar]; var textEnd: Int; var cost: Float; var back: Int }
            var reached: [Reached] = []
            var ending = [[Int: [Int]]](repeating: [:], count: scalars.count + 1)
            ending[0][0] = [-1]
            for start in 0..<scalars.count {
                for (textStart, previous) in ending[start] {
                    for node in starting[start] {
                        let surface = node.extra.map { Array($0.surface.unicodeScalars) }
                            ?? node.entry.map { Array(view.surface($0).unicodeScalars) } ?? Array(scalars[node.start..<node.end])
                        let textEnd = textStart + surface.count
                        guard textEnd <= written.count, written[textStart..<textEnd].elementsEqual(surface) else { continue }
                        var best: (cost: Float, back: Int)?
                        for index in previous {
                            let before = index < 0 ? Float(0) : reached[index].cost
                            let rightClass = index < 0 ? settings.beginClass : reached[index].node.rightClass
                            let cost = before + view.connectionCost(rightClass, node.leftClass) + node.cost
                            if best == nil || cost < best!.cost { best = (cost, index) }
                        }
                        guard let best else { continue }
                        ending[node.end][textEnd, default: []].append(reached.count)
                        reached.append(Reached(node: node, surface: surface, textEnd: textEnd, cost: best.cost, back: best.back))
                    }
                }
            }
            guard let last = ending[scalars.count][written.count]?.filter({ $0 >= 0 }).min(by: { reached[$0].cost < reached[$1].cost }) else { return nil }
            var words: [Word] = []
            var cursor = last
            while cursor >= 0 {
                let item = reached[cursor]
                words.append(Word(surface: String(String.UnicodeScalarView(item.surface)), range: item.node.start..<item.node.end, leftClass: item.node.leftClass,
                                  rightClass: item.node.rightClass, cost: item.node.cost, meaning: item.node.meaning, total: item.cost, extraKind: item.node.extra?.kind))
                cursor = item.back
            }
            return Path(words: words.reversed(), cost: reached[last].cost)
        }
    }

    /// 品詞の接続のコスト(前の語の右の品詞，次の語の左の品詞)
    public func connectionCost(after rightClass: Int, before leftClass: Int) -> Float {
        dictionary.withView { $0.connectionCost(rightClass, leftClass) }
    }

    /// 経路を文節に分けたときの，頭の文節の語の数(文節の決まりが無ければ 1 語ずつ)
    public func firstClauseLength(of path: Path) -> Int {
        guard let rules = settings.clauses, !path.words.isEmpty else { return min(1, path.words.count) }
        for index in path.words.indices.dropFirst() where rules.startsClause(leftClass: path.words[index].leftClass, after: path.words[index - 1].rightClass) {
            return index
        }
        return path.words.count
    }

    /// ひらがな(ぁ〜ゖ，ゝゞ)をカタカナの UTF-16 にする．それ以外はそのまま(BMP の外は U+FFFD)
    static func katakanaUnit(_ scalar: Unicode.Scalar) -> UInt16 {
        let value = scalar.value
        if (0x3041...0x3096).contains(value) || value == 0x309D || value == 0x309E { return UInt16(value + 0x60) }
        return value <= 0xFFFF ? UInt16(value) : 0xFFFD
    }
}
