import Foundation
import HajimeApplication
import HajimeDomain
import HajimeEngine
import HajimePersistence

/// 評価用の文 1 つ．期待する変換は表記の揺れを並べて複数持てる
struct EvaluationCase {
    var reading: String
    var expected: [String]
    var leftContext: String?

    /// 評価用の文のファイルに，読める行が 1 つも無い
    struct EmptyFile: Error, CustomStringConvertible {
        var file: String
        var description: String { "評価用の文が 1 つもありません: \(file)" }
    }

    /// 読み<TAB>期待する変換(| で区切って複数)<TAB>左の文脈(任意)．# で始まる行と空の行は読み飛ばす．
    /// 行の区切りは LF と CRLF のどちらでも読む(Windows で取り出したファイル)．読める行が無ければ投げる
    static func load(from file: String) throws -> [EvaluationCase] {
        let cases = try String(contentsOfFile: file, encoding: .utf8)
            .split(whereSeparator: \.isNewline)
            .filter { !$0.hasPrefix("#") && !$0.isEmpty }
            .compactMap { line -> EvaluationCase? in
                let columns = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                guard columns.count >= 2 else { return nil }
                // --start-of-text: 左の文脈の無い行を，前に何も無いと分かっている入力(欄の先頭)として流す．付けなければ，前が分からない入力(アプリが教えない)
                let missing: String? = CommandLine.arguments.contains("--start-of-text") ? "" : nil
                let context = columns.count >= 3 && !columns[2].isEmpty ? columns[2] : missing
                return EvaluationCase(reading: columns[0], expected: columns[1].split(separator: "|").map(String.init), leftContext: context)
            }
        guard !cases.isEmpty else { throw EmptyFile(file: file) }
        return cases
    }
}

@MainActor
enum Evaluation {
    /// 正解が入っているかを数える候補の数．語彙の評価で，辞書に語があるのに同じ読みの別の表記が先に出たものを見分けるため
    static let candidateWindow = 10

    /// 評価用の文を変換して，期待どおりになった割合・上位の候補に正解が入った割合・1 回の変換の時間を出す
    /// fusion なら，Space と同じく変換の前に合議を求める(ADR 0016 の案 2)．時間には合議の分も含める
    static func conversion(cases: [EvaluationCase], engine: any ConversionEngine, terms: (any TermDictionaryLookup)? = nil, fusion: Bool = false) {
        conversion(cases: cases, makeSession: { engine.makeEvaluationSession() }, terms: terms, fusion: fusion)
    }

    /// conversion と同じ評価を，渡したセッションで行う(自作のエンジンのセッションも同じ物差しで測る)
    static func conversion(cases: [EvaluationCase], makeSession: () -> any KanaKanjiConverting & CandidateFusing, terms: (any TermDictionaryLookup)? = nil,
                           fusion: Bool = false) {
        let clock = ContinuousClock()
        var passed = 0
        var listed = 0
        var errorRates: [Double] = []
        var durations: [Duration] = []
        for item in cases {
            // 文ごとに新しいセッションにして，前の文の変換や学習の影響を受けないようにする
            let base = makeSession()
            let session = newSession(base, context: item.leftContext, terms: terms)
            var candidates: [String] = []
            durations.append(clock.measure {
                if fusion { base.prepareFusion(for: item.reading) }
                candidates = wholeCandidates(session, item.reading)
            })
            let output = candidates.first ?? item.reading
            let ok = item.expected.contains(output)
            if ok { passed += 1 }
            let rank = candidates.prefix(candidateWindow).firstIndex { item.expected.contains($0) }
            if rank != nil { listed += 1 }
            errorRates.append(minimumCharacterErrorRate(expected: item.expected, output: output))
            let note = ok ? "" : "   期待: \(item.expected.joined(separator: " か "))" + (rank.map { "(\($0 + 1) 番目の候補)" } ?? "")
            print("\(ok ? "○" : rank == nil ? "×" : "△")  \(item.reading)\(contextNote(item))  → \(output)\(note)")
        }
        let sorted = durations.sorted()
        let accuracy = Double(passed) / Double(cases.count) * 100
        let listedRate = Double(listed) / Double(cases.count) * 100
        let meanErrorRate = errorRates.reduce(0, +) / Double(errorRates.count) * 100
        print(String(format: "正解: %d / %d (%.1f%%)  上位 %d 候補: %.1f%%  MinCER: %.2f%%", passed, cases.count, accuracy, candidateWindow, listedRate, meanErrorRate)
              + "  変換の時間 中央値: \(sorted[sorted.count / 2])  90%: \(sorted[min(sorted.count - 1, sorted.count * 9 / 10)])  最大: \(sorted.last!)")
    }

    /// 1 問ぶんの候補と時間．tools/evaluation/complementarity.py が読む(ほかのエンジンの結果も同じ形で書く)．
    /// pool・scores・scoreMilliseconds は --score を付けたときだけ出す(検証木で採点した候補と点数)
    private struct CandidateRecord: Encodable {
        var id: Int
        var candidates: [String]
        var milliseconds: Double
        var pool: [String]?
        var scores: [Double?]?
        var scoreMilliseconds: Double?
    }

    private struct TextScores: Encodable {
        var id: Int
        var scores: [Double?]
        var milliseconds: Double
    }

    /// 1 行 1 つの JSON(reading・context・candidates の text．candidates の代わりに texts の文字列の並びでもよい)を読み，
    /// 表記ごとの log P(表記，出力の終わり | 読み，左の文脈)を JSON Lines で出す(--score-texts)．
    /// --zenzai に渡したモデルで，変換の候補を採点するときと同じ求め方(候補の木を 1 回の推論にまとめる)を使う．
    /// 別に求めた値と照らし合わせて，同じプロンプトで採点できているかを確かめるため
    static func scoreTexts(file: String, engine: AzooKeyConverterEngine) throws {
        let clock = ContinuousClock()
        let encoder = JSONEncoder()
        let lines = try String(contentsOfFile: file, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: true)
        for (index, line) in lines.enumerated() {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let reading = object["reading"] as? String else { continue }
            let context = (object["context"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let texts = (object["texts"] as? [String]) ?? ((object["candidates"] as? [[String: Any]]) ?? []).compactMap { $0["text"] as? String }
            // 採点はエンジンのセッションでする(記号などを足す包みは採点の口を持たない)
            let session = engine.makeEvaluationSession()
            session.setLeftContext(context)
            var scores: [Double?] = []
            let duration = clock.measure { scores = session.scores(of: texts, reading: reading, before: "", after: "") }
            guard let output = try? encoder.encode(TextScores(id: index, scores: scores, milliseconds: milliseconds(duration))) else { continue }
            print(String(decoding: output, as: UTF8.self))
        }
    }

    /// 仲裁役の 1 行(--dump-arbiter)．点の意味は ArbiterReport と同じ
    private struct ArbiterRecord: Encodable {
        struct Scored: Encodable {
            var text: String
            var score: Double
            var model: Double?

            private enum CodingKeys: String, CodingKey { case text, score, model }

            func encode(to encoder: any Encoder) throws {
                var container = encoder.container(keyedBy: CodingKeys.self)
                try container.encode(text, forKey: .text)
                try container.encode(score, forKey: .score)
                try container.encode(model, forKey: .model)
            }
        }

        var set: String
        var id: Int
        var readingLength: Int
        var called: Bool
        var listed: [Scored]
        var generationTried: Bool
        var generatedText: String?
        var generated: Scored?
        var choice: Int
        /// 変換の第 1 候補(仲裁役のあと)
        var output: String
        /// 合議(仲裁役)と変換の時間(ミリ秒)．--evaluate の 1 行の時間と同じ測り方
        var milliseconds: Double

        private enum CodingKeys: String, CodingKey {
            case set, id, readingLength, called, listed, generationTried, generatedText, generated, choice, output, milliseconds
        }

        // 無い値も null として書く(読む側が，項目の有無で分けなくてよいように)
        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(set, forKey: .set)
            try container.encode(id, forKey: .id)
            try container.encode(readingLength, forKey: .readingLength)
            try container.encode(called, forKey: .called)
            try container.encode(listed, forKey: .listed)
            try container.encode(generationTried, forKey: .generationTried)
            try container.encode(generatedText, forKey: .generatedText)
            try container.encode(generated, forKey: .generated)
            try container.encode(choice, forKey: .choice)
            try container.encode(output, forKey: .output)
            try container.encode(milliseconds, forKey: .milliseconds)
        }
    }

    /// 評価用の文を --evaluate と同じ流れで変換し，仲裁役で比べた候補と点数と，作った文を JSON Lines で出す(--dump-arbiter)．
    /// モデルを学習した側が，仲裁役の値(文を作らせる読みの字数・罰など)を開発用の文で選ぶため
    static func dumpArbiter(cases: [EvaluationCase], set: String, engine: AzooKeyConverterEngine, terms: (any TermDictionaryLookup)?) {
        engine.recordsArbiterReports = true
        let clock = ContinuousClock()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "inf", negativeInfinity: "-inf", nan: "nan")
        func scored(_ item: ArbiterReport.Scored) -> ArbiterRecord.Scored { ArbiterRecord.Scored(text: item.text, score: item.score, model: item.model) }
        for (index, item) in cases.enumerated() {
            // 文ごとに新しいセッションにして，前の文の変換や学習の影響を受けないようにする
            let base = engine.makeEvaluationSession()
            let session = newSession(base, context: item.leftContext, terms: terms)
            var candidates: [String] = []
            let duration = clock.measure {
                base.prepareFusion(for: item.reading)
                candidates = wholeCandidates(session, item.reading)
            }
            let report = (base as? any ArbiterReporting)?.arbiterReport(for: item.reading)
            let record = ArbiterRecord(set: set, id: index, readingLength: item.reading.count, called: report?.called ?? false,
                                       listed: (report?.listed ?? []).map(scored), generationTried: report?.generationTried ?? false,
                                       generatedText: report?.generatedText, generated: report?.generated.map(scored), choice: report?.choice ?? 0,
                                       output: candidates.first ?? item.reading, milliseconds: milliseconds(duration))
            guard let line = try? encoder.encode(record) else { continue }
            print(String(decoding: line, as: UTF8.self))
        }
    }

    /// 古典エンジンの候補の 1 つ(表記・語の区切り(表記と読みの字数の組)・エンジンの点数)
    private struct RankedCandidate: Encodable {
        var text: String
        var words: [[String]]
        var score: Double
    }

    private struct ClassicalRecord: Encodable {
        var id: Int
        var reading: String
        var context: String
        var candidates: [RankedCandidate]
        var milliseconds: Double
    }

    private struct PartialRecord: Encodable {
        var id: Int
        var cut: Int
        var reading: String
        var context: String
        /// 正解の文を辞書で読みにそろえて語に切り，切れ目までの前半
        var expected: String
        var candidates: [RankedCandidate]
    }

    /// 文ごとに，正解の文を辞書で読みにそろえて語に切り，語の切れ目で切った「途中までの読み」(打ちかけの読み)を作り，
    /// その読みの古典エンジンの候補(上位 count 個．語の区切りと点つき)と正解の前半を，--dump-ranked と同じ形の JSON Lines に出す(--dump-partials)．
    /// 切る所は，読みの長さの low〜high の割合に入る語の切れ目から cuts 個まで(行ごとに決まる選び方)．short が真の行は，最初の語の切れ目で切る(単語だけの短い入力)．
    /// 打ちかけの読みと短い入力で，選び直しのモデルが崩れないかを測り，学ばせるため
    static func dumpPartials(cases: [EvaluationCase], engine: any ConversionEngine, count: Int, cuts: Int, low: Double, high: Double, shortShare: Double) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        for (index, item) in cases.enumerated() {
            guard let expected = item.expected.first, !expected.isEmpty else { continue }
            let base = engine.makeEvaluationSession()
            guard let words = base.alignedWords(of: expected, reading: item.reading), words.count >= 2 else { continue }
            // 語の切れ目(読みの字数と表記の字数の累計)．最後(文の終わり)は除く
            var ends: [(reading: Int, text: Int)] = []
            var readingCount = 0, textCount = 0
            for word in words.dropLast() {
                readingCount += word.readingCount
                textCount += word.text.count
                ends.append((readingCount, textCount))
            }
            // 行ごとに決まる選び方(同じ入力なら同じ所で切る)
            var state = UInt64(index) &* 0x9E37_79B9_7F4A_7C15 &+ 1
            func next() -> Double {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return Double(state >> 11) / Double(1 << 53)
            }
            let total = item.reading.count
            var chosen: [(reading: Int, text: Int)] = []
            if next() < shortShare, let first = ends.first {
                chosen = [first]
            } else {
                var inside = ends.filter { Double($0.reading) >= low * Double(total) && Double($0.reading) <= high * Double(total) }
                while chosen.count < cuts, !inside.isEmpty {
                    chosen.append(inside.remove(at: min(Int(next() * Double(inside.count)), inside.count - 1)))
                }
            }
            for (cut, end) in chosen.sorted(by: { $0.reading < $1.reading }).enumerated() {
                let reading = String(item.reading.prefix(end.reading))
                let session = newSession(base, context: item.leftContext)
                var seen = Set<String>()
                let ranked = session.candidates(for: reading).filter { $0.readingCount == reading.count && seen.insert($0.text).inserted }.prefix(count).map { candidate in
                    RankedCandidate(text: candidate.text, words: candidate.words.map { [$0.text, String($0.readingCount)] }, score: candidate.score)
                }
                let record = PartialRecord(id: index, cut: cut, reading: reading, context: item.leftContext ?? "", expected: String(expected.prefix(end.text)), candidates: Array(ranked))
                guard let line = try? encoder.encode(record) else { continue }
                print(String(decoding: line, as: UTF8.self))
            }
        }
    }

    private struct ExpandedCandidate: Encodable {
        var text: String
        var words: [[String]]
        /// エンジンが並べたときの点数(古典の候補だけ．差し替えた文は nil)
        var score: Double?
        /// 辞書で表記を読みにそろえたときの点数(すべての候補で同じ物差し．そろえられなければ nil)
        var aligned: Double?
        /// 古典エンジンが出していない，語を 1 つ差し替えて作った文か
        var added: Bool
    }

    private struct ExpandedRecord: Encodable {
        var id: Int
        var reading: String
        var context: String
        var candidates: [ExpandedCandidate]
    }

    /// 文ごとに，読み全体の候補(上位 count 個)と，1 位の文の語を 1 つずつ同じ読みの別の候補(文節の候補．上位 alternatives 個)に差し替えた文を，
    /// --dump-ranked と同じ形の JSON Lines に出す(--dump-swaps)．差し替えた文には added を付け，すべての候補に辞書でそろえたときの点数(aligned)を付ける．
    /// 候補を広げたときに，正解が候補に入る割合と，選び直しのモデルの値を決め直すため
    static func dumpSwaps(cases: [EvaluationCase], engine: AzooKeyConverterEngine, count: Int, alternatives: Int) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        for (index, item) in cases.enumerated() {
            let base = engine.makeEvaluationSession()
            let session = newSession(base, context: item.leftContext)
            var seen = Set<String>()
            let ranked = session.candidates(for: item.reading).filter { $0.readingCount == item.reading.count && seen.insert($0.text).inserted }
            guard let top = ranked.first else { continue }
            let words = { (list: [Candidate.Word]) in list.map { [$0.text, String($0.readingCount)] } }
            var candidates = ranked.prefix(count).map { candidate in
                ExpandedCandidate(text: candidate.text, words: words(candidate.words), score: candidate.score,
                                  aligned: base.alignedScore(of: candidate.text, reading: item.reading), added: false)
            }
            let characters = Array(item.reading)
            var start = 0
            for (at, word) in top.words.enumerated() {
                defer { start += word.readingCount }
                guard start + word.readingCount <= characters.count else { break }
                let reading = String(characters[start..<(start + word.readingCount)])
                let others = base.segmentCandidates(for: reading).filter { $0.readingCount == word.readingCount && $0.text != word.text }
                for other in others.prefix(alternatives) {
                    var texts = top.words.map(\.text)
                    texts[at] = other.text
                    let text = texts.joined()
                    guard seen.insert(text).inserted else { continue }
                    candidates.append(ExpandedCandidate(text: text, words: words(base.alignedWords(of: text, reading: item.reading) ?? []), score: nil,
                                                        aligned: base.alignedScore(of: text, reading: item.reading), added: true))
                }
            }
            let record = ExpandedRecord(id: index, reading: item.reading, context: item.leftContext ?? "", candidates: candidates)
            guard let line = try? encoder.encode(record) else { continue }
            print(String(decoding: line, as: UTF8.self))
        }
    }

    /// 文ごとに，読み全体の候補を上位 count 個まで，語の区切りとエンジンの点数つきで JSON Lines に出す(--dump-ranked)．
    /// 候補を選び直すモデルを，エンジンが実際に出す候補で学ばせるため．AI のモデルを渡さずに動かせば，古典エンジンの候補になる．
    /// 語の区切りは，語の表記と，その語に当たる読みの字数(words の 1 つが [表記, 字数])
    static func dumpRanked(cases: [EvaluationCase], engine: AzooKeyConverterEngine, count: Int) {
        dumpRanked(cases: cases, makeSession: { engine.makeEvaluationSession() }, count: count)
    }

    /// dumpRanked と同じ形で，渡したセッションの候補を出す(自作のエンジンと比べるため)
    static func dumpRanked(cases: [EvaluationCase], makeSession: () -> any KanaKanjiConverting, count: Int) {
        let clock = ContinuousClock()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        for (index, item) in cases.enumerated() {
            let session = newSession(makeSession(), context: item.leftContext)
            var found: [Candidate] = []
            let duration = clock.measure { found = session.candidates(for: item.reading) }
            var seen = Set<String>()
            let ranked = found.filter { $0.readingCount == item.reading.count && seen.insert($0.text).inserted }.prefix(count).map { candidate in
                RankedCandidate(text: candidate.text, words: candidate.words.map { [$0.text, String($0.readingCount)] }, score: candidate.score)
            }
            let record = ClassicalRecord(id: index, reading: item.reading, context: item.leftContext ?? "", candidates: Array(ranked), milliseconds: milliseconds(duration))
            guard let line = try? encoder.encode(record) else { continue }
            print(String(decoding: line, as: UTF8.self))
        }
    }

    /// 評価用の文ごとに，読み全体の候補(上位 dumpCount 個)と 1 回の変換の時間を JSON Lines で出す．
    /// エンジンどうしの相補性(どれかが正解した割合・割れる率)を tools/evaluation/complementarity.py で測るため．
    /// scores なら，Zenzai の候補と Zenzai を使わない変換の候補(分岐図の文節の候補と同じ求め方)を合わせ，検証木で採点した点数も出す
    static func dump(cases: [EvaluationCase], engine: AzooKeyConverterEngine, scores: Bool) {
        let clock = ContinuousClock()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        for (index, item) in cases.enumerated() {
            let base = engine.makeEvaluationSession()
            let session = newSession(base, context: item.leftContext)
            var candidates: [String] = []
            let duration = clock.measure { candidates = wholeCandidates(session, item.reading) }
            var record = CandidateRecord(id: index, candidates: Array(candidates.prefix(dumpCount)), milliseconds: milliseconds(duration))
            if scores {
                let reading = item.reading
                let lattice = base.segmentCandidates(for: reading).filter { $0.readingCount == reading.count }.map(\.text)
                var pool: [String] = []
                for text in candidates.prefix(dumpCount) + lattice where !pool.contains(text) { pool.append(text) }
                var values: [Double?] = []
                let scoring = clock.measure { values = base.scores(of: pool, reading: reading, before: "", after: "") }
                record.pool = pool
                record.scores = values
                record.scoreMilliseconds = milliseconds(scoring)
            }
            guard let line = try? encoder.encode(record) else { continue }
            print(String(decoding: line, as: UTF8.self))
        }
    }

    /// jinen だけで 1 文を変換した時間と，NFKC にして比べた正解の数を出す(合議に使う jinen の大きさを選ぶため)．
    /// 最初の 1 文はモデルの準備を含むので，測る前に 1 回変換しておく
    static func benchJinen(cases: [EvaluationCase], engine: AzooKeyConverterEngine) {
        let clock = ContinuousClock()
        guard let first = cases.first, engine.jinenConversion(reading: first.reading, leftContext: first.leftContext) != nil else {
            print("jinen を使えません(--zenzai と --jinen を渡してください)")
            return
        }
        var times: [Double] = []
        var passed = 0
        for item in cases {
            var output: String?
            times.append(milliseconds(clock.measure { output = engine.jinenConversion(reading: item.reading, leftContext: item.leftContext) }))
            let normalized = output?.precomposedStringWithCompatibilityMapping
            if item.expected.contains(where: { $0.precomposedStringWithCompatibilityMapping == normalized }) { passed += 1 }
        }
        times.sort()
        print(String(format: "jinen: %@  正解(NFKC): %d / %d  1 文の時間: 中央値 %.1fms  90%% %.1fms  最大 %.1fms",
                     engine.resolvedJinenVariant?.rawValue ?? "?", passed, cases.count,
                     times[times.count / 2], times[min(times.count - 1, times.count * 9 / 10)], times[times.count - 1]))
    }

    /// 検証木の採点 1 回の時間を測る．文ごとに変換してプロンプトを KV に置いたあと(Space を押したときと同じ)，
    /// 新しいセッション(点数を覚えていない)で同じ候補を repeats 回採点し，文ごとの最小と中央値をまとめる．
    /// ほかのプロセスが GPU を使っていると延びるので，文ごとの最小を「混んでいないときの時間」の目安にする
    static func benchScoring(cases: [EvaluationCase], engine: AzooKeyConverterEngine, repeats: Int) {
        let clock = ContinuousClock()
        var minimums: [Double] = []
        var medians: [Double] = []
        var limits: [Int] = []
        var scored: [Int] = []
        for item in cases {
            let base = engine.makeEvaluationSession()
            let session = newSession(base, context: item.leftContext)
            let candidates = wholeCandidates(session, item.reading)
            let lattice = base.segmentCandidates(for: item.reading).filter { $0.readingCount == item.reading.count }.map(\.text)
            var pool: [String] = []
            for text in candidates.dropFirst() + lattice where !pool.contains(text) { pool.append(text) }
            guard !pool.isEmpty else { continue }
            var times: [Double] = []
            for _ in 0..<repeats {
                let fresh = engine.makeEvaluationSession()
                fresh.setLeftContext(item.leftContext)
                limits.append(engine.candidateTreeTokenLimit)
                var values: [Double?] = []
                times.append(milliseconds(clock.measure { values = fresh.scores(of: pool, reading: item.reading, before: "", after: "") }))
                scored.append(values.compactMap { $0 }.count)
            }
            times.sort()
            minimums.append(times[0])
            medians.append(times[times.count / 2])
        }
        func summary(_ values: [Double]) -> String {
            let sorted = values.sorted()
            return String(format: "中央値 %.1fms  90%% %.1fms  最大 %.1fms", sorted[sorted.count / 2], sorted[sorted.count * 9 / 10], sorted.last ?? 0)
        }
        let sortedLimits = limits.sorted()
        print("採点した文: \(minimums.count)  1 回の採点の時間(文ごとの最小): \(summary(minimums))")
        print("1 回の採点の時間(文ごとの中央値): \(summary(medians))")
        print("評価するトークンの数の上限: 中央値 \(sortedLimits[sortedLimits.count / 2])  最小 \(sortedLimits.first ?? 0)  採点できた表記の数: 中央値 \(scored.sorted()[scored.count / 2])")
    }

    private static func milliseconds(_ duration: Duration) -> Double {
        (Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18) * 1000
    }

    /// dump で出す候補の数．上位 10 の再現率と並べ替えの余地を測るので，それより多めに出す
    static let dumpCount = 20

    /// 期待する変換のうち最も近いものとの文字誤り率(編集距離 ÷ 期待する文の文字数)．AJIMEE-Bench の MinCER と同じ測り方
    static func minimumCharacterErrorRate(expected: [String], output: String) -> Double {
        expected.filter { !$0.isEmpty }
            .map { Double(editDistance(Array($0), Array(output))) / Double($0.count) }
            .min() ?? 0
    }

    /// 文字単位の編集距離(置き換え・削除・挿入をそれぞれ 1 と数える)
    static func editDistance(_ a: [Character], _ b: [Character]) -> Int {
        var previous = Array(0...b.count)
        for (i, x) in a.enumerated() {
            var current = [i + 1] + Array(repeating: 0, count: b.count)
            for (j, y) in b.enumerated() {
                current[j + 1] = min(previous[j + 1] + 1, current[j] + 1, previous[j] + (x == y ? 0 : 1))
            }
            previous = current
        }
        return previous[b.count]
    }

    /// 打っている途中の表示を評価する．読みを 1 文字ずつ増やし，各時点で見せる文字が
    /// 最後の変換結果の先頭と食い違った回数(誤った途中表示．「らい」で「雷」など)を数える．かなのまま見せた時点は誤りに数えない
    /// 打っている途中の表示を数える．途中の表示のうち，最後に確定する文と食い違う漢字やカタカナを見せたものを誤りとする．
    /// 末尾がかなのまま食い違うのは，続きを打てば直るので誤りにしない
    static func live(cases: [EvaluationCase], engine: AzooKeyConverterEngine) {
        let rule = LiveConversionRule()
        var steps = 0, wrong = 0, converted = 0
        for item in cases {
            let session = newSession(engine, context: item.leftContext)
            let final = best(session, item.reading)
            var mistakes: [String] = []
            // 打鍵が止まる前の表示として求める(アプリと同じく，併用なら速いモデル，Zenzai が遅い環境なら Zenzai なしで求める)
            session.setTyping(true)
            defer { session.setTyping(false) }
            for length in 1..<item.reading.count {
                let prefix = String(item.reading.prefix(length))
                let candidate = session.candidates(for: prefix).first { $0.readingCount == prefix.count }
                let shown = candidate.map { rule.display(of: $0, reading: prefix, settled: false) } ?? prefix
                steps += 1
                if shown == prefix { continue }
                converted += 1
                let common = zip(shown, final).prefix { $0 == $1 }.count
                if shown.dropFirst(common).contains(where: { !isHiragana($0) }) {
                    wrong += 1
                    mistakes.append("\(prefix)→\(shown)")
                }
            }
            if !mistakes.isEmpty { print("\(item.reading) → \(final)  誤った途中表示: \(mistakes.joined(separator: " "))") }
        }
        print("途中の時点: \(steps)  変換して見せた: \(converted)  誤った途中表示: \(wrong)")
    }

    /// 打ち間違いの補正を評価する．1 行は「打ったキー<TAB>直したあとの文(直さないのが正しければ =)」．
    /// 「=」のあとに文を書いたときは，直さずにその文を見せれば正しい(英語の混ざる文．「=pythonがすごい」)．
    /// ライブ変換で打鍵が止まったときと同じに見直し，直した(点線)・示した(「もしかして」)・何もしない，のどれになったかを数える
    /// 打ち間違いの補正を，アプリと同じ道筋(打つ → 止まる → 別の変換器で訂正を求める → 見直す)で測る．
    /// service が無い(Zenzai なし)ときは訂正を求めずに見直す
    /// typingInterval を与えると，その間隔でキーを打ったときと同じに，打鍵の合間(correctionPrefetchDelay 止まったあと)に訂正を前もって求め，
    /// 次のキーで取り消す．打ち終えたあとも，見直すまで(correctionDelay)のあいだ前もって求める．見直しの時間は止まってから correctionDelay たったあとから測る
    static func typo(file: String, engine: any ConversionEngine, service: (any EvaluationTypoService)?, typingInterval: Double? = nil, interruptInterval: Double? = nil) throws {
        let lines = try String(contentsOfFile: file, encoding: .utf8).split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("#") && !$0.isEmpty }
        let clock = ContinuousClock()
        var counts: [String: Int] = [:]
        var durations: [Duration] = []
        var keyDurations: [Duration] = []
        // 英単語かどうかは，アプリと同じく同梱の英単語のデータと英語の語の辞書でも答える．OS の単語の一覧(/usr/share/dict/words)だけだと，
        // 一覧の無い環境(Linux のコンテナ)では英単語を 1 語も知らず，英語の混ざる文(「pythonがすごい」)を日本語に直してしまう
        let store = StaticSettings(DefaultSettings.settings)
        let lexicon = EnglishTermLexicon(EnglishWordListLexicon(languageEvaluationLexicon(), words: EnglishWordFile(url: EnglishTermCheck.bundledWordsURL),
                                                                frequencies: EnglishTermCheck.frequencies),
                                         terms: EnglishTerms(bundled: EnglishTermFile(url: EnglishTermCheck.bundledURL), settings: store))
        /// 打鍵の合間に訂正を前もって求める．seconds たったら取り消す(次のキーが来た)．取り消さないときは見直しで待つ
        func prefetch(_ session: InputSession, for seconds: Double, cancels: Bool) -> Task<Void, Never>? {
            guard let service, seconds > DefaultSettings.correctionPrefetchDelay else { return nil }
            RunLoop.main.run(until: Date().addingTimeInterval(DefaultSettings.correctionPrefetchDelay))
            guard let request = session.prefetchRequest else { return nil }
            let task = Task { await service.prefetch(forKeys: request.keys, leftContext: request.leftContext) }
            RunLoop.main.run(until: Date().addingTimeInterval(seconds - DefaultSettings.correctionPrefetchDelay))
            if cancels { task.cancel() }
            return task
        }
        // 訂正を求めているあいだ，同じモデルを使う変換を割り込ませる(変換に順番を譲っても，訂正の結果が変わらないことを確かめる)
        let interrupter = interruptInterval.map { ConversionInterrupter(session: engine.makeEvaluationSession(), interval: $0) }
        defer { interrupter?.stop() }
        for line in lines {
            let columns = line.split(separator: "\t").map(String.init)
            guard columns.count == 2 else { continue }
            forgetPreviousInference(engine: engine, service: service)
            let session = InputSession(converter: engine.makeEvaluationSession(), lexicon: lexicon, settings: store, typoService: service)
            for key in columns[0] {
                let keyStart = clock.now
                _ = session.handle(KeyEvent(.character(key)), context: InputContext())
                keyDurations.append(clock.now - keyStart)
                if let typingInterval { _ = prefetch(session, for: typingInterval, cancels: true) }
            }
            var marked = MarkedText.empty
            var note: String?
            let pending = typingInterval.flatMap { _ in prefetch(session, for: DefaultSettings.liveCorrectionDelay, cancels: false) }
            let start = clock.now
            var actions = session.settle(context: InputContext())
            if let service, let request = session.correctionRequest {
                session.provideCorrections(waitFor {
                    await pending?.value
                    return await service.corrections(forKeys: request.keys, leftContext: request.leftContext)
                })
            }
            actions += session.review(context: InputContext())
            durations.append(clock.now - start)
            for action in actions {
                if case .setMarkedText(let text) = action { marked = text }
                if case .showNote(let shown) = action { note = shown.text }
            }
            let applied = marked.segments.contains { $0.style == .correction }
            let suggested = note?.hasPrefix("もしかして") == true
            let outcome: String
            if columns[1].hasPrefix("=") {
                // 正しい文が複数あれば | で区切ってある(英語の語の辞書にある語は，打ったままと辞書の書き方の両方: python と Python)
                let expected = columns[1].dropFirst().split(separator: "|")
                outcome = applied ? "誤って直した" : suggested ? "誤って示した"
                    : expected.isEmpty || expected.contains { marked.text == $0 } ? "正しく直さなかった" : "直さなかったが違う文"
            } else if applied {
                outcome = columns[1].split(separator: "|").contains { marked.text == $0 } ? "正しく直した" : "違う文に直した"
            } else if suggested {
                // 案内には直す語句を含む文節だけが出るので，Tab で直したあとの文で比べる
                // 直した直後は末尾の短い語をかなで見せるので，打鍵が止まったあとの表示で比べる
                let accepted = (session.handle(KeyEvent(.tab), context: InputContext()).actions + session.settle(context: InputContext()))
                    .compactMap { if case .setMarkedText(let text) = $0 { text.text } else { nil } }.last
                outcome = columns[1].split(separator: "|").contains { accepted == String($0) } ? "正しく示した" : "違う文を示した"
            } else if columns[1].split(separator: "|").contains(where: { marked.text == $0 }) {
                // 打ったままの読みでも期待どおりの文になる(「こんにちわ」→「こんにちは」)．直す必要が無い
                outcome = "直さずに正しい文"
            } else {
                outcome = "直せなかった"
            }
            counts[outcome, default: 0] += 1
            print("\(outcome)  \(columns[0]) → \(marked.text)\(note.map { "  [\($0)]" } ?? "")")
        }
        let sorted = durations.sorted()
        print(counts.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: "  "))
        print("見直しの時間 中央値: \(sorted[sorted.count / 2])  90%: \(sorted[sorted.count * 9 / 10])  最大: \(sorted.last!)")
        let keys = keyDurations.sorted()
        if !keys.isEmpty {
            print("1 キーの処理の時間 中央値: \(keys[keys.count / 2])  99%: \(keys[keys.count * 99 / 100])  最大: \(keys.last!)")
        }
    }

    /// 訂正の候補ごとの材料と判定を TSV で出す(打ち間違いの割合と境目を確かめるため)．打ち終えた文のキーをそのまま訂正に渡す(1 キーずつ打つ段取りは省く)．
    /// 列: 文の番号, 期待(= なら直さないのが正しい), 打ったキー, 候補のキー, 言語モデルの差(打ったままとの), 打ち間違いの割合の対数, 候補の変換(期待のある文だけ), 正解か, 打ったままの言語モデルの点, 打ったままと候補の，辞書での変換のもっともらしさ．
    /// 文ごとの最後の行は「判定」と，直す(apply)・示す(suggest)・何もしない(none)，選んだキー，その変換，正解か
    static func correctionFeatures(file: String, engine: AzooKeyConverterEngine, service: (any EvaluationTypoService)?) throws {
        let lines = try String(contentsOfFile: file, encoding: .utf8).split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("#") && !$0.isEmpty }
        let converter = engine.makeEvaluationSession()
        let rule = ReadingCorrectionRule(level: .standard), errors = TypingErrorModel()
        for (number, line) in lines.enumerated() {
            let columns = line.split(separator: "\t").map(String.init)
            guard columns.count >= 2 else { continue }
            let keys = columns[0], expected = columns[1], reading = KeyEditSearch.rawReading(of: keys)
            let isCorrectAsTyped = expected.hasPrefix("=")
            let candidates = service.map { service in waitFor { await service.corrections(forKeys: [keys], leftContext: nil) }[keys] ?? [] }
                ?? converter.typoCorrections(forKeys: keys)
            func text(_ keys: String) -> String {
                let reading = KeyEditSearch.rawReading(of: keys)
                return converter.candidates(for: reading).first { $0.readingCount == reading.count }?.text ?? reading
            }
            func isExpected(_ text: String) -> Bool { !isCorrectAsTyped && expected.split(separator: "|").contains { text == $0 } }
            guard let base = candidates.first(where: { $0.keys == keys })?.languageModelScore ?? candidates.map(\.languageModelScore).min() else {
                print([String(number), expected, keys, "判定", "none", "", "", "0"].joined(separator: "\t"))
                continue
            }
            for candidate in candidates.sorted(by: { $0.score > $1.score }) where candidate.keys != keys {
                let ratio = log(exp(errors.logRatio(typed: keys, intended: candidate.keys))
                    + errors.habit(typedReading: reading, intendedReading: KanaWidth.hiragana(from: candidate.reading)).rate)
                let gain = candidate.languageModelScore - base
                // 見込みの無い候補は変換しない(遅いため)
                let shown = isCorrectAsTyped || gain + ratio < -3 ? "" : text(candidate.keys)
                print([String(number), expected, keys, candidate.keys, String(format: "%.3f", gain), String(format: "%.3f", ratio), shown, isExpected(shown) ? "1" : "0",
                       String(format: "%.3f", base), String(format: "%.3f", converter.plausibility(of: reading)),
                       String(format: "%.3f", converter.plausibility(of: KanaWidth.hiragana(from: candidate.reading))),
                       candidate.endScore.map { String(format: "%.3f", $0) } ?? "-"]
                    .joined(separator: "\t"))
            }
            let decision = rule.decision(among: candidates, reading: reading, typedKeys: keys, dictionary: converter.plausibility(of:))
            let kind = decision.map { if case .apply = $0 { "apply" } else { "suggest" } } ?? "none"
            let chosen = decision.map { text($0.correction.keys) } ?? ""
            print([String(number), expected, keys, "判定", kind, decision?.correction.keys ?? "", chosen, isExpected(chosen) ? "1" : "0"].joined(separator: "\t"))
        }
    }

    /// 英字入力(自動)で語ごとに英語と日本語を見分けた結果を評価する．1 行は「打ったキー<TAB>入る文<TAB>前の文字列(任意)<TAB>種別(任意)」．
    /// 打ったキーの空白は Space を押したもの．最後に Enter を押し，入力欄に入った文字(確定した文字とアプリに渡した空白)を比べる
    /// style は入力方式(既定は英字入力(自動))．ローマ字入力で英単語を見分けた結果(R-02)も同じ文で確かめられる．
    /// asApp なら，アプリと同じく英語の語の辞書(R-24)と，候補を足す変換器(SupplementedConverter)を通す．
    /// 打ったキーの「…」は打鍵が止まったとき(InputSession.settle)まで，「‥」はさらに止まって打ち間違いを見直す(InputSession.review)ところまで進める．
    /// 「‥」はアプリと同じ道筋(打鍵の合間の処理 → 止まったとき → 訂正を求める → 見直す)を通る．reviewsAtPause なら「…」も「‥」として扱う．
    /// 4 列目に種別の印があれば，種別ごとの正解の数も出す
    static func language(file: String, engine: any ConversionEngine, service: (any EvaluationTypoService)? = nil, style: InputStyle = .englishAuto,
                         asApp: Bool = false, reviewsAtPause: Bool = false) throws {
        let lines = try String(contentsOfFile: file, encoding: .utf8).split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("#") && !$0.isEmpty }
        // 見直しまで進める行が無ければ，訂正を別のところで求める関数を渡さない(これまでの TSV の結果を変えないため)
        let reviews = reviewsAtPause || lines.contains { $0.prefix { $0 != "\t" }.contains("‥") }
        var settings = DefaultSettings.settings
        settings.inputStyle = style
        if CommandLine.arguments.contains("--list") { settings.candidatePresentation = .list }
        if CommandLine.arguments.contains("--no-english-candidates") { settings.englishWordCandidates = false }
        let store = StaticSettings(settings)
        let spellChecker = languageEvaluationLexicon()
        let terms = EnglishTerms(bundled: EnglishTermFile(url: EnglishTermCheck.bundledURL), settings: store)
        let lexicon: any EnglishLexicon = asApp
            ? EnglishTermLexicon(EnglishWordListLexicon(spellChecker, words: EnglishWordFile(url: EnglishTermCheck.bundledWordsURL),
                                                         frequencies: EnglishTermCheck.frequencies), terms: terms)
            : spellChecker
        var passed = 0
        // 種別(4 列目)ごとの正解の数と行の数．出てきた順に並べる
        var categories: [(name: String, passed: Int, total: Int)] = []
        for line in lines {
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard columns.count >= 2 else { continue }
            let converter: any KanaKanjiConverting = asApp
                ? SupplementedConverter(engine.makeEvaluationSession(), settings: store, calendar: SystemCalendar(clock: { Date() }), englishTerms: terms)
                : engine.makeEvaluationSession()
            let session = InputSession(converter: converter, lexicon: lexicon, settings: store, typoService: reviews ? service : nil)
            var text = ""
            var precedingText = columns.count >= 3 && !columns[2].isEmpty ? columns[2] : nil
            // Enter の前に見えていた文字(--shows-marked で出す)
            var marked = ""
            // 打鍵が止まったときに出た案内(「もしかして」など．--shows-notes で出す)
            var note = ""
            // 最後に出た一覧の上位 3 件(--shows-candidates で出す．--list で一覧表示にする)
            var listed: [String] = []
            func press(_ key: KeyEvent.Key, _ typed: String) {
                let context = InputContext(precedingText: session.isComposing ? nil : (precedingText ?? "") + text)
                let result = session.handle(KeyEvent(key), context: context)
                for action in result.actions {
                    if case .commit(let value) = action { text += value }
                    if case .setMarkedText(let value) = action { marked = value.text }
                    if case .showCandidates(let panel) = action { listed = panel.entries.prefix(CommandLine.arguments.contains("--shows-more") ? 6 : 3).map(\.text) }
                }
                if !result.handled { text += typed }
            }
            /// 打鍵が止まった．reviews なら，打鍵の合間の処理を済ませてから止まったときの処理を行い，訂正を求めて見直すところまで進める
            func pause(reviews: Bool) {
                var steps = 0
                while reviews, session.awaitsDeferredConversion, steps < DefaultSettings.maximumMixedWordKeys * 2 {
                    session.performDeferredConversion()
                    steps += 1
                }
                var actions = session.settle(context: InputContext())
                if reviews {
                    if let service, let request = session.correctionRequest {
                        session.provideCorrections(waitFor { await service.corrections(forKeys: request.keys, leftContext: request.leftContext) })
                    }
                    actions += session.review(context: InputContext())
                }
                for action in actions {
                    if case .setMarkedText(let value) = action { marked = value.text }
                    if case .showNote(let value) = action { note = value.text }
                }
            }
            // 「⎋」は Esc，「⌫」は Backspace，「⇥」は Tab，「↓」は ↓，「⏎」は途中の Enter，「…」は打鍵が止まったとき，「‥」はさらに止まって打ち間違いを見直すとき
            for character in columns[0] {
                switch character {
                case " ": press(.space, " ")
                case "⎋": press(.escape, "")
                case "⌫": press(.backspace, "")
                case "⇥": press(.tab, "")
                case "↓": press(.down, "")
                case "⏎": press(.enter, "")
                case "…": pause(reviews: reviewsAtPause)
                case "‥": pause(reviews: true)
                default: press(.character(character), String(character))
                }
            }
            let shown = marked
            press(.enter, "")
            precedingText = nil
            // 正解が複数ある行は「|」で区切ってある
            let ok = columns[1].split(separator: "|", omittingEmptySubsequences: false).contains { text == $0 }
            if ok { passed += 1 }
            if columns.count >= 4, !columns[3].isEmpty {
                let index = categories.firstIndex { $0.name == columns[3] } ?? categories.endIndex
                if index == categories.endIndex { categories.append((columns[3], 0, 0)) }
                categories[index].total += 1
                if ok { categories[index].passed += 1 }
            }
            let before = CommandLine.arguments.contains("--shows-marked") ? "   Enter の前: \(shown)" : ""
            let candidates = CommandLine.arguments.contains("--shows-candidates") ? "   候補: \(listed.joined(separator: " / "))" : ""
            let notes = CommandLine.arguments.contains("--shows-notes") ? "   案内: \(note)" : ""
            print("\(ok ? "○" : "×")  \(columns[0]) → \(text)\(ok ? "" : "   期待: \(columns[1])")\(before)\(candidates)\(notes)")
        }
        for category in categories { print("種別 \(category.name): \(category.passed) / \(category.total)") }
        print("正解: \(passed) / \(lines.count)")
    }

    /// 英字入力(自動)で 1 行の文字を 1 キーずつ打ったときの，InputSession.handle の時間(ミリ秒)．
    /// 行は「打ったキー<TAB>…」の 1 列目．空白は Space．line は 1 から数えた行の番号(行ごとに別のプロセスで測るため)．
    /// idles なら，キーごとに打鍵の合間の処理(InputSession.performDeferredConversion)を残りが無くなるまで行い，1 回ずつの時間も出す．
    /// settles なら，キーごとに打鍵が止まったときの処理(InputSession.settle)も行い，その時間も出す(どちらも打鍵の時間には含めない)．
    /// 最後に Enter を押した時間も出す．打った文字列は出さず，キーの番号と時間だけを出す
    static func languageKeyTimes(file: String, line: Int, idles: Bool, settles: Bool, engine: any ConversionEngine) throws {
        let lines = try String(contentsOfFile: file, encoding: .utf8).split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("#") && !$0.isEmpty }
        guard lines.indices.contains(line - 1), let keys = lines[line - 1].split(separator: "\t").first else { return }
        var settings = DefaultSettings.settings
        settings.inputStyle = .englishAuto
        let session = InputSession(converter: engine.makeEvaluationSession(), lexicon: languageEvaluationLexicon(), settings: StaticSettings(settings))
        let clock = ContinuousClock()
        var text = ""
        var times: [Double] = []
        var settleTimes: [Double] = []
        var idleTimes: [Double] = []
        func milliseconds(_ duration: Duration) -> Double {
            Double(duration.components.attoseconds) / 1e15 + Double(duration.components.seconds) * 1000
        }
        func press(_ key: KeyEvent.Key) -> Double {
            let context = InputContext(precedingText: session.isComposing ? nil : text)
            var result: KeyResult?
            let elapsed = clock.measure { result = session.handle(KeyEvent(key), context: context) }
            for action in result?.actions ?? [] { if case .commit(let value) = action { text += value } }
            return milliseconds(elapsed)
        }
        for character in keys {
            times.append(press(character == " " ? .space : .character(character)))
            var row = String(format: "キー %d\t%.3f", times.count, times.last ?? 0)
            if idles {
                var steps: [Double] = []
                while session.awaitsDeferredConversion, steps.count < DefaultSettings.maximumMixedWordKeys * 2 {
                    steps.append(milliseconds(clock.measure { session.performDeferredConversion() }))
                }
                idleTimes += steps
                row += String(format: "\t合間 %d 回 最大 %.3f", steps.count, steps.max() ?? 0)
            }
            if settles {
                settleTimes.append(milliseconds(clock.measure { _ = session.settle(context: InputContext(precedingText: nil)) }))
                row += String(format: "\t止まったとき %.3f", settleTimes.last ?? 0)
            }
            print(row)
        }
        let enter = press(.enter)
        func summary(_ title: String, _ values: [Double]) {
            let sorted = values.sorted()
            guard !sorted.isEmpty else { return }
            func percentile(_ value: Double) -> Double { sorted[min(sorted.count - 1, Int(Double(sorted.count) * value))] }
            print(title + String(format: " %d  中央値 %.3f ms  95%% %.3f ms  最大 %.3f ms", sorted.count, percentile(0.5), percentile(0.95), sorted.last ?? 0))
        }
        summary("キーの数", times)
        summary("合間の 1 回", idleTimes)
        summary("止まったとき", settleTimes)
        print(String(format: "Enter %.3f ms", enter))
    }

    private static func isHiragana(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { (0x3041...0x309F).contains($0.value) }
    }

    /// アプリと同じく，エンジンの候補に記号・日付・並べ替え(SupplementedConverter)を既定の設定で足したもの
    private static func newSession(_ engine: any ConversionEngine, context: String?, terms: (any TermDictionaryLookup)? = nil) -> any KanaKanjiConverting {
        newSession(engine.makeEvaluationSession(), context: context, terms: terms)
    }

    private static func newSession(_ base: any KanaKanjiConverting, context: String?, terms: (any TermDictionaryLookup)? = nil) -> any KanaKanjiConverting {
        let settings = StaticSettings(DefaultSettings.settings)
        let session = SupplementedConverter(base, settings: settings, calendar: SystemCalendar(clock: { Date() }),
                                            terms: terms, englishTerms: EnglishTermCheck.appTerms(settings: settings))
        session.setLeftContext(context)
        // アプリと同じく，打つ前に左の文脈を AI モデルに読ませておく
        session.warmUp(leftContext: context)
        session.settleWarmUp()
        return session
    }

    /// 読み全体に対応する第 1 候補．無ければ読みのまま
    private static func best(_ session: any KanaKanjiConverting, _ reading: String) -> String {
        session.candidates(for: reading).first { $0.readingCount == reading.count }?.text ?? reading
    }

    /// 読み全体に対応する候補を，出る順に重なりなく並べたもの
    private static func wholeCandidates(_ session: any KanaKanjiConverting, _ reading: String) -> [String] {
        var seen = Set<String>()
        return session.candidates(for: reading).filter { $0.readingCount == reading.count }.map(\.text).filter { seen.insert($0).inserted }
    }

    private static func contextNote(_ item: EvaluationCase) -> String {
        item.leftContext.map { "(文脈: \($0))" } ?? ""
    }
}

/// 決まった間隔で，まだ求めていない変換を頼み続けるもの(--evaluate-typo --interrupts <秒>)
@MainActor
private final class ConversionInterrupter {
    private var timer: Timer?
    private var count = 0
    private let session: any KanaKanjiConverting

    init(session: any KanaKanjiConverting, interval: Double) {
        self.session = session
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.count += 1
                // 前の文字を毎回変え，前の結果を使い回さずにモデルを使わせる
                self.session.endComposition()
                self.session.setLeftContext("\(self.count)番目の例です。")
                _ = self.session.candidates(for: "きょうはいいてんきです")
            }
        }
    }

    func stop() {
        timer?.invalidate()
        print("割り込ませた変換: \(count) 回")
    }
}

/// 非同期の処理を，メインのランループを回しながら待つ(試す道具の入り口は同期で動くため)
@MainActor
func waitFor<T: Sendable>(_ operation: @escaping @Sendable () async -> T) -> T {
    let box = ResultBox<T>()
    Task.detached { box.value = await operation() }
    while box.value == nil { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    return box.value!
}

private final class ResultBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T?
    var value: T? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
