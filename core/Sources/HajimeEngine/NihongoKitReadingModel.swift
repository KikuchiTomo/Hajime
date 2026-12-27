import Foundation
import HajimeDomain
import HajimeInference

/// nihongoKit を読みの言語モデルとして使い，打ったキーの読みのもっともらしさを求める(R-02 の打ち間違いの訂正)．
///
/// nihongoKit は「[文脈の印 + 左の文脈] + 入力の印 + 読み(カタカナ) + 出力の印 + 表記」の形で学んでいる．
/// 入力の印のあとに続く読みのトークンの対数確率の和を，その読みのもっともらしさとする(出力の印は足さない．打っている途中の読みも比べるため)．
///
/// 求め方の工夫:
/// - 打ちかけのローマ字(「…あk」の k)は，まだかなになっていない．その字で始まりうるかな(か・き・く・け・こ・きゃ・っ など)の
///   どれかが次に来る確率を足す．打ちかけの字を捨てたり，打ち間違いとみなしたりしない
/// - 読みのあとに句読点が来る確率(文や節がそこで終わる確率)は，読みの最後の位置の分布から一緒に求める(推論を足さない)
/// - 候補はトークンの並びの辞書順に評価する．前の候補と頭が同じぶんは KV のキャッシュを使い回すので，違うところから先だけを推論する
/// - 打ったままの読みの各位置の分布を残しておき，1 か所を直した読みの，違い始めるトークンの確率を推論せずに見積もる(guidedGains)
/// - 直した読みは，打ったままと同じ並びに戻ってから DefaultSettings.typoRescoringWindow トークン先までだけを推論し，その先は打ったままの確率を使う．
///   CPU だけでも候補ごとの時間が読みの長さによらない(どの PC でも同じ計算をするので，結果は同じ)
///
/// 推論の文脈(InferenceSession)を持つので，1 つの並びの処理(NihongoKitTypoService のアクター)の中だけで使う
final class NihongoKitReadingModel {
    private let model: LanguageModel
    private let session: InferenceSession
    /// トークンごとの，戻した文字列の最初の字(カタカナ)．空の文字列や制御のトークンは nil
    private let firstCharacters: [Character?]
    /// 読みの終わり(出力の印)のトークン
    private let outputToken: Int32?
    /// 次の字が句読点になるトークン
    private let clauseEndTokens: [Int32]
    /// 打ちかけのローマ字ごとの，次に来うるかなで始まるトークン
    private var pendingTokens: [String: [Int32]] = [:]
    /// 最後に使ったプロンプトの頭のトークン
    private var headTokens: [String: [Int32]] = [:]
    /// 求めた読みの点(プロンプトの頭と読みごと)
    private var scores: [ScoreKey: Score] = [:]
    private let table: RomajiTable

    private static let inputTag = "\u{EE00}"
    private static let outputTag = "\u{EE01}"
    private static let contextTag = "\u{EE02}"

    /// 読みの点．likelihood は読みのトークンの対数確率の和(打ちかけの字の分を含む)，clauseEnd は次に句読点が来る確率の対数
    struct Score: Equatable {
        var likelihood: Double
        var clauseEnd: Double?
    }

    private struct ScoreKey: Hashable {
        var head: String
        var reading: String
        /// 窓で区切って採点したときの，先を借りた打ったままの読み(最後まで推論したときは nil)
        var basis: String?
    }

    init(file: URL, table: RomajiTable = .standard) throws(InferenceError) {
        model = try LanguageModel(contentsOf: file)
        session = InferenceSession(model: model, contextLength: DefaultSettings.typoReadingContextLength)
        self.table = table
        let tokenizer = model.tokenizer
        let firstCharacters: [Character?] = (0..<tokenizer.vocabularySize).map { token in
            let text = String(decoding: tokenizer.bytes(of: Int32(token)), as: UTF8.self)
            // 語の頭の印(U+2581)と空白は字に数えない
            return text.drop { $0 == "\u{2581}" || $0 == " " }.first.map { KanaWidth.katakana(from: String($0)).first ?? $0 }
        }
        self.firstCharacters = firstCharacters
        outputToken = tokenizer.token(of: Array(Self.outputTag.utf8))
        let marks = Set(DefaultSettings.clauseEndMarks.compactMap(\.first))
        clauseEndTokens = firstCharacters.indices.filter { firstCharacters[$0].map(marks.contains) == true }.map(Int32.init)
    }

    /// 左の文脈からプロンプトの頭(入力の印まで)を作る
    static func head(leftContext: String?) -> String {
        let left = String((leftContext ?? "").suffix(DefaultSettings.maximumLeftContextLength))
        return (left.isEmpty ? "" : contextTag + left) + inputTag
    }

    /// 打ったままの読みを推論した結果．1 か所を直した読みの見積もり(guidedGains)と，直した読みの採点(scores)に使う
    struct Reference {
        fileprivate let head: String
        /// 打ったままの読み(かなにならない英字もそのまま)
        fileprivate let text: String
        fileprivate let tokens: [Int32]
        fileprivate let start: Int
        /// 位置 start - 1 からの各位置のロジット(最後の行は読みのあとの分布)
        fileprivate let logits: Logits
        /// 位置 start からの各トークンの対数確率
        fileprivate let likelihoods: [Double]
    }

    /// 打ったままの読みを 1 回推論する．英字が残っても(かなにならない字も)そのまま推論する．どこでモデルが驚いたかが分かれば足りるため
    func reference(typedKeys: String, head: String) -> Reference? {
        let text = KeyEditSearch.rawReading(of: typedKeys, table: table)
        guard !text.isEmpty, let (tokens, start) = tokenized(text, head: head),
              let (logits, likelihoods) = run(tokens, start: start, allRows: true) else { return nil }
        return Reference(head: head, text: text, tokens: tokens, start: start, logits: logits, likelihoods: likelihoods)
    }

    /// キーの並びの読みの点．かなにならない英字が読みの途中にあれば nil(打ちかけのローマ字が最後に残るだけなら求める)．
    /// reference(同じ頭の打ったままの読み)を渡すと，直した読みは，打ったままと同じに戻ってから DefaultSettings.typoRescoringWindow トークン先までを推論し，
    /// その先は打ったままの読みの確率を使う(直したところの影響は近くに出る．遠くまで推論し直すと，候補ごとに読みの長さだけ時間がかかる)．
    /// shouldStop が true を返したら，残りは求めずに nil にする
    func scores(forKeys keys: [String], head: String, reference: Reference?, shouldStop: () -> Bool) -> [Score?] {
        let reference = reference?.head == head ? reference : nil
        let readings = keys.map { Self.reading(of: $0, table: table) }
        var pending: [(index: Int, key: ScoreKey, tokens: [Int32], start: Int, tail: String, cut: Int?)] = []
        var results = [Score?](repeating: nil, count: keys.count)
        for (index, reading) in readings.enumerated() {
            guard let reading, let (tokens, start) = tokenized(reading.kana, head: head) else { continue }
            let cut = reading.pending.isEmpty ? reference.flatMap { Self.cut(tokens, start: start, reference: $0) } : nil
            let key = ScoreKey(head: head, reading: reading.text, basis: cut == nil ? nil : reference?.text)
            if let known = scores[key] {
                results[index] = known
                continue
            }
            if let reference, cut == nil, reading.pending.isEmpty, tokens == reference.tokens {
                // 打ったままの読みは，推論し直さない
                let score = Score(likelihood: reference.likelihoods.reduce(0, +),
                                  clauseEnd: logProbabilitySum(reference.logits, row: reference.logits.rowCount - 1, tokens: clauseEndTokens))
                remember(score, key: key)
                results[index] = score
                continue
            }
            pending.append((index, key, tokens, start, reading.pending, cut))
        }
        // 頭の同じ並びを続けて評価する(KV のキャッシュを使い回す)
        pending.sort { $0.tokens.lexicographicallyPrecedes($1.tokens) }
        for item in pending {
            if shouldStop() { return results.map { _ in nil } }
            if let known = scores[item.key] {
                results[item.index] = known
                continue
            }
            let score: Score?
            if let cut = item.cut, let reference {
                score = evaluate(item.tokens, start: item.start, cut: cut, reference: reference)
            } else {
                score = evaluate(item.tokens, start: item.start, pendingTail: item.tail)
            }
            guard let score else { continue }
            remember(score, key: item.key)
            results[item.index] = score
        }
        return results
    }

    /// 直した読み(tokens)を推論する長さ．打ったままの読みと同じに戻ってから typoRescoringWindow トークン先まで．最後まで推論するなら nil
    private static func cut(_ tokens: [Int32], start: Int, reference: Reference) -> Int? {
        guard start == reference.start else { return nil }
        let typed = reference.tokens
        let common = zip(tokens, typed).prefix { $0 == $1 }.count
        let limit = min(tokens.count, typed.count) - common
        let suffix = zip(tokens.reversed(), typed.reversed()).prefix { $0 == $1 }.count
        let cut = tokens.count - min(suffix, limit) + DefaultSettings.typoRescoringWindow
        return cut < tokens.count ? cut : nil
    }

    /// 1 か所を直した読み(edited)ごとの，打ったままに対する見込みの差．打ったままの読みの各位置の次のトークンの分布から，
    /// 直した読みが打ったままと違い始めるトークンの確率の差を求める(直した読みは推論しない)
    func guidedGains(edited: [String], reference: Reference) -> [Double] {
        let logits = reference.logits
        var normalizers: [Int: Double] = [:]
        func logProbability(row: Int, token: Int32) -> Double {
            let index = row - logits.firstPosition
            let normalizer = normalizers[index] ?? logits.values.withUnsafeBufferPointer { buffer in
                Logits.logSumExp(buffer.baseAddress! + index * logits.vocabularySize, count: logits.vocabularySize)
            }
            normalizers[index] = normalizer
            return Double(logits.values[index * logits.vocabularySize + Int(token)]) - normalizer
        }
        // 読みが終わるところは，出力の印が来るとみる
        let end = outputToken ?? model.tokenizer.eosToken
        let typed = reference.tokens
        return edited.map { reading in
            guard let (tokens, start) = tokenized(reading, head: reference.head), start == reference.start else { return 0 }
            let common = zip(tokens, typed).prefix { $0 == $1 }.count
            guard common >= start else { return 0 }
            let row = common - 1
            let editedNext = common < tokens.count ? tokens[common] : end
            let typedNext = common < typed.count ? typed[common] : end
            return logProbability(row: row, token: editedNext) - logProbability(row: row, token: typedNext)
        }
    }

    /// 求めた点と推論のキャッシュを捨てる
    func forget() {
        scores = [:]
        session.reset()
        previous = (0, [])
    }

    // MARK: - 推論

    /// 読み(カタカナにする前)のトークンの並びと，読みの最初のトークンの位置．文脈の長さを超えれば nil
    private func tokenized(_ reading: String, head: String) -> (tokens: [Int32], start: Int)? {
        let tokenizer = model.tokenizer
        let headTokens = headTokens[head] ?? tokenizer.tokenize(Self.prepared(head), addSpecial: true, parseSpecial: false)
        if self.headTokens[head] == nil { self.headTokens = [head: headTokens] }
        let tokens = tokenizer.tokenize(Self.prepared(head + KanaWidth.katakana(from: reading)), addSpecial: true, parseSpecial: false)
        // 頭と読みの境目でトークンがつながることがあるので，頭だけのトークンと同じところまでを頭とみる
        let start = zip(tokens, headTokens).prefix { $0 == $1 }.count
        guard start > 0, start < tokens.count, tokens.count < session.contextLength else { return nil }
        return (tokens, start)
    }

    /// トークンの並びの，位置 start からの対数確率の和と，最後の位置の分布から求める打ちかけの字の分・句読点の確率
    private func evaluate(_ tokens: [Int32], start: Int, pendingTail: String) -> Score? {
        guard let (logits, likelihoods) = run(tokens, start: start) else { return nil }
        var likelihood = likelihoods.reduce(0, +)
        let last = logits.rowCount - 1
        var clauseEnd: Double?
        if pendingTail.isEmpty {
            clauseEnd = logProbabilitySum(logits, row: last, tokens: clauseEndTokens)
        } else {
            // 打ちかけのローマ字: その字で始まりうるかなのどれかが次に来る確率
            guard let tail = logProbabilitySum(logits, row: last, tokens: continuationTokens(after: pendingTail)) else { return nil }
            likelihood += tail
        }
        guard likelihood.isFinite else { return nil }
        return Score(likelihood: likelihood, clauseEnd: clauseEnd)
    }

    /// 直した読みを cut トークンまで推論し，その先は打ったままの読みの確率を借りる(読みのあとの句読点の確率も打ったままのもの)
    private func evaluate(_ tokens: [Int32], start: Int, cut: Int, reference: Reference) -> Score? {
        // 位置 cut - 1 のトークンの確率は，その前までを推論した最後の行から求める(cut - 1 のトークンそのものは推論しない)
        guard let (logits, likelihoods) = run(Array(tokens[..<(cut - 1)]), start: start) else { return nil }
        let last = logits.logProbability(row: logits.rowCount - 1, token: tokens[cut - 1])
        let shift = reference.tokens.count - tokens.count
        let borrowed = (cut..<tokens.count).reduce(0.0) { $0 + reference.likelihoods[$1 + shift - reference.start] }
        let likelihood = likelihoods.reduce(0, +) + last + borrowed
        guard likelihood.isFinite else { return nil }
        return Score(likelihood: likelihood,
                     clauseEnd: logProbabilitySum(reference.logits, row: reference.logits.rowCount - 1, tokens: clauseEndTokens))
    }

    /// トークンの並びを推論し，位置 start - 1 から最後の 1 つ前までの各位置で次のトークンが来る対数確率と，推論した位置からのロジットを返す．
    /// 前に推論した並びと頭が同じぶんは推論しない(違い始める位置の 1 つ前の分布から求め直す)．返すロジットの最後の行は，並びの次の分布
    /// allRows なら，頭が同じでも読みの最初の位置からのロジットを返す(KV のキャッシュは使う)
    private func run(_ tokens: [Int32], start: Int, allRows: Bool = false) -> (logits: Logits, likelihoods: [Double])? {
        let common = previous.start == start && !allRows ? zip(session.cachedTokens, tokens).prefix { $0 == $1 }.count : 0
        let first = max(start - 1, min(common, tokens.count) - 1)
        let reused = previous.likelihoods.prefix(first - (start - 1))
        guard reused.count == first - (start - 1), let logits = try? session.logits(for: tokens, from: first) else {
            previous = (start, [])
            return nil
        }
        var likelihoods = Array(reused)
        for position in first..<(tokens.count - 1) {
            likelihoods.append(logits.logProbability(row: position - first, token: tokens[position + 1]))
        }
        previous = (start, likelihoods)
        return (logits, likelihoods)
    }

    /// 直前に推論した並びの読みの最初の位置と，そこからの位置ごとの次のトークンの対数確率(頭の同じ次の並びで使い回す)
    private var previous: (start: Int, likelihoods: [Double]) = (0, [])

    private func logProbabilitySum(_ logits: Logits, row: Int, tokens: [Int32]) -> Double? {
        guard !tokens.isEmpty else { return nil }
        return logits.values.withUnsafeBufferPointer { buffer in
            let base = buffer.baseAddress! + row * logits.vocabularySize
            let normalizer = Logits.logSumExp(base, count: logits.vocabularySize)
            let sum = tokens.reduce(0.0) { $0 + exp(Double(base[Int($1)]) - normalizer) }
            return sum > 0 ? log(sum) : nil
        }
    }

    /// 打ちかけのローマ字のあとに来うるかなで始まるトークン
    private func continuationTokens(after pending: String) -> [Int32] {
        if let known = pendingTokens[pending] { return known }
        let kana = Set(Self.kana(continuing: pending, table: table).map { KanaWidth.katakana(from: String($0)).first ?? $0 })
        let found = firstCharacters.indices.filter { firstCharacters[$0].map(kana.contains) == true }.map(Int32.init)
        pendingTokens[pending] = found
        return found
    }

    private func remember(_ score: Score, key: ScoreKey) {
        if scores.count >= DefaultSettings.maximumTypoReadingScores { scores.removeAll() }
        scores[key] = score
    }

    // MARK: - 読み

    /// キーの並びの読み．kana はかなになった部分，pending は最後に残った打ちかけのローマ字．読みの途中にかなにならない字があれば nil
    struct Reading {
        var kana: String
        var pending: String
        var text: String { kana + pending }
    }

    static func reading(of keys: String, table: RomajiTable) -> Reading? {
        var composition = Composition(table: table)
        for key in keys { composition.insertRomaji(key) }
        let whole = composition.conversionReading
        guard !whole.isEmpty else { return nil }
        // 打ちかけの字がかなに決まる(n → ん)なら，打ちかけとみない
        guard whole.contains(where: { $0.isASCII && $0.isLetter }) else { return Reading(kana: whole, pending: "") }
        let kana = composition.kana, pending = composition.pending
        guard !kana.isEmpty, !pending.isEmpty, !kana.contains(where: { $0.isASCII && $0.isLetter }), whole == kana + pending else { return nil }
        return Reading(kana: kana, pending: pending)
    }

    /// 打ちかけのローマ字 pending に続けて打つと出うるかなの最初の字．子音 1 つなら，重ねた「っ」も出うる
    static func kana(continuing pending: String, table: RomajiTable) -> Set<Character> {
        var result = Set(table.entries.compactMap { $0.key.hasPrefix(pending) ? $0.value.first : nil })
        if pending.count == 1, let letter = pending.first, letter.isLetter, !"aiueon".contains(letter) { result.insert("っ") }
        return result
    }

    /// nihongoKit の語の分け方に合わせる(空白は和字の空白，改行は除く．NihongoKitScorer と同じ)
    private static func prepared(_ text: String) -> String {
        text.replacingOccurrences(of: " ", with: "\u{3000}").replacingOccurrences(of: "\n", with: "")
    }
}
