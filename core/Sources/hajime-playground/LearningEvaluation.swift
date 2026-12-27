import Foundation
import HajimeApplication
import HajimeDomain
import HajimeEngine
import HajimePersistence

/// 学習の評価用の文 1 つ．同じ読みで正解の表記が分かれる語(同音の対)の組に属する
struct LearningCase {
    enum Role: String {
        /// 誤っていれば直して確定する文
        case teach
        /// teach と同じ表記が正解の別の文
        case same
        /// teach と同じ読みで，別の表記が正解の文
        case other
    }

    var group: String
    var role: Role
    var reading: String
    var expected: [String]
    /// 見る語とその前後の字．変換した文にこの並びがあれば，その語は合ったとみる．無ければ文全体で比べる
    var focus: String?
    /// 正解の表記の中での見る語の位置(字の数)
    var focusRange: Range<Int>?

    /// 組の番号<TAB>役割<TAB>読み<TAB>正解の表記(| で区切って複数)<TAB>見る部分(任意)<TAB>語の位置(任意．始め-終わり)．
    /// # で始まる行と空の行は読み飛ばす．読める行が無ければ投げる
    static func load(from file: String) throws -> [LearningCase] {
        let cases = try String(contentsOfFile: file, encoding: .utf8)
            .split(whereSeparator: \.isNewline)
            .filter { !$0.hasPrefix("#") && !$0.isEmpty }
            .compactMap { line -> LearningCase? in
                let columns = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                guard columns.count >= 4, let role = Role(rawValue: columns[1]) else { return nil }
                let focus = columns.count >= 5 && !columns[4].isEmpty ? columns[4] : nil
                let bounds = columns.count >= 6 ? columns[5].split(separator: "-").compactMap { Int($0) } : []
                return LearningCase(group: columns[0], role: role, reading: columns[2], expected: columns[3].split(separator: "|").map(String.init),
                                    focus: focus, focusRange: bounds.count == 2 && bounds[0] < bounds[1] ? bounds[0]..<bounds[1] : nil)
            }
        guard !cases.isEmpty else { throw EvaluationCase.EmptyFile(file: file) }
        return cases
    }
}

/// 直して確定したあとの変換を測る(学習の効き目と巻き添え)．
///
/// 組ごとに，学習を消してから組のすべての文を変換し(学習なしの第 1 候補)，teach の文をアプリと同じ InputSession で
/// 直して確定し(Space，誤った文節に移る，正解の候補を選ぶ，Enter)，新しいセッションですべての文をもう一度変換する．
/// teach の見る語が学習なしで合っている組は，same に誤った文があればその文を teach にする(直す場面を増やすため)．
/// 学習の置き場所は一時ディレクトリ(PlaygroundEngine)で，利用者の学習データには触れない．
/// 言語モデルの結果は必ず待って測るので(waitsForInference)，採点を待たずに出す遅い環境の動きとは違う
@MainActor
enum LearningEvaluation {
    enum Condition: String {
        /// 直して確定する手順を飛ばす(学習なしの値)
        case none
        /// 変換エンジンの学習だけ
        case current
        /// 変換エンジンの学習と文脈学習(R-33)
        case context
        /// 文脈学習だけ(変換エンジンには何も学ばせない)
        case contextAlone

        var usesContext: Bool { self == .context || self == .contextAlone }
    }

    /// 文脈学習だけを測るときは，変換エンジンの学習を読むだけ(空のまま)にする
    private static func prepare(_ engine: HajimeConverterEngine, for condition: Condition) {
        guard condition == .contextAlone else { return }
        var settings = DefaultSettings.settings.usingPassedModels()
        settings.learning = .readOnly
        engine.apply(settings)
    }

    /// 直したときの点差がこれより小さいと，言語モデルは選んだ表記を強く退けている(まとめに割合を出す境目)
    static let strongRejectionMargin = -5.5

    /// 第 1 候補と，その文節(読みと表記)．語の並びから文節に切れなければ clauses は nil
    private struct Conversion {
        var text: String
        var clauses: [(reading: String, text: String)]?
    }

    /// 直した文節ひとつ
    private struct Fix {
        var reading: String
        var rejected: String
        var chosen: String
        /// 前の文節の表記．文頭なら nil
        var previous: String?
        /// 選んだ表記と退けた表記の点数の差(言語モデルの対数確率)．求められなければ nil
        var margin: Double?
    }

    private enum Teaching {
        /// 見る語が誤っていて，直して確定した
        case fixed([Fix])
        /// 見る語は合っていて，そのまま(ほかの文節を直して)確定した
        case confirmed
        /// 正解にたどり着けなかった
        case unreachable
        /// 確定しなかった(学習なしの条件，打てない読み)
        case skipped
    }

    private struct Tally {
        var total = 0
        var changed = 0
        var wrongBefore = 0
        var repaired = 0
        var rightBefore = 0
        var broken = 0

        mutating func add(before: Bool, after: Bool, changed: Bool) {
            total += 1
            if changed { self.changed += 1 }
            if before {
                rightBefore += 1
                if !after { broken += 1 }
            } else {
                wrongBefore += 1
                if after { repaired += 1 }
            }
        }

        mutating func add(_ other: Tally) {
            total += other.total
            changed += other.changed
            wrongBefore += other.wrongBefore
            repaired += other.repaired
            rightBefore += other.rightBefore
            broken += other.broken
        }
    }

    /// 同じ利用者が文を上から順に打ち，誤った変換を直して確定していくとみて，Space の直後の文が期待する文と同じだった数を測る．
    /// 学習は初めに 1 回だけ消し，あとは溜めていく．学習なし(none)では確定せずに次の文へ進む
    static func runSequence(cases: [EvaluationCase], engine: HajimeConverterEngine, condition: Condition, emoji: any EmojiLooking) {
        engine.waitsForInference = true
        engine.resetLearning()
        prepare(engine, for: condition)
        var settings = DefaultSettings.settings
        settings.contextLearning = condition.usesContext
        let corrections = FileCorrectionLedgerStore(
            fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("hajime-learning-evaluation-\(UUID().uuidString)"), settings: StaticSettings(settings))
        let lexicon = WordListLexicon()
        emit("条件: \(condition.rawValue)．上から順に打ち，直して確定する")
        var correct = 0, total = 0, unreachable = 0
        for item in cases {
            guard let keys = OperationEvaluation.typingKeys(for: item.reading) else { continue }
            let driver = OperationEvaluation.Driver(engine: engine, lexicon: lexicon, presentation: settings.candidatePresentation, leftContext: item.leftContext,
                                                    reranking: true, emoji: emoji, corrections: corrections, adjust: { $0.contextLearning = settings.contextLearning })
            for key in keys { driver.press(key) }
            guard driver.text == item.reading else { continue }
            driver.press(KeyEvent(.space))
            let shown = driver.text
            let isRight = item.expected.contains(shown)
            total += 1
            if isRight { correct += 1 }
            emit("\(isRight ? "○" : "×")\t\(item.reading)\t\(shown)" + (isRight ? "" : "\t\(item.expected.joined(separator: "|"))"))
            let reached = condition != .none && (isRight || OperationEvaluation.reach(driver, expected: item.expected) != nil)
            if condition != .none, !reached { unreachable += 1 }
            if reached {
                driver.press(KeyEvent(.enter))
            } else {
                for _ in 0..<3 { driver.press(KeyEvent(.escape)) }
            }
        }
        emit("== 合った文 \(correct) / \(total) (\(percent(correct, total)))  直せなかった文 \(unreachable)  記録 \(corrections.ledger.records.count) 行")
    }

    /// 1 行を出す．長くかかるので，ファイルに書き出すときも進み具合が見えるよう，ためずにすぐ書く
    private static func emit(_ line: String) {
        FileHandle.standardOutput.write(Data((line + "\n").utf8))
    }

    static func run(cases: [LearningCase], engine: HajimeConverterEngine, condition: Condition, fusion: Bool, flushes: Bool, emoji: any EmojiLooking) {
        // 結果を負荷で変えないよう，言語モデルの結果を必ず待つ
        engine.waitsForInference = true
        prepare(engine, for: condition)
        emit("条件: \(condition.rawValue)．言語モデルの結果は必ず待つ(採点を待たずに出す遅い環境の動きとは違う)")
        let lexicon = WordListLexicon()
        var settings = DefaultSettings.settings
        settings.contextLearning = condition.usesContext
        let store = StaticSettings(settings)
        // 記録は組ごとに消す．ファイルには書き出さない
        let corrections = FileCorrectionLedgerStore(
            fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("hajime-learning-evaluation-\(UUID().uuidString)"), settings: store)
        var order: [String] = []
        var groups: [String: [LearningCase]] = [:]
        for item in cases {
            if groups[item.group] == nil { order.append(item.group) }
            groups[item.group, default: []].append(item)
        }
        // 学習なしの変換は組をまたいで同じなので，読みごとに覚えておく
        var baselines: [String: Conversion] = [:]
        var fixedGroups = 0
        var confirmedGroups = 0
        var unreachableGroups = 0
        var skippedGroups = 0
        var reproduced = 0
        // 役割と，teach をどう確定したかごとの数．strict は文全体，focus は見る語で比べる
        var strict: [String: Tally] = [:]
        var focused: [String: Tally] = [:]
        var margins: [Double] = []
        var fixesWithoutMargin = 0
        // 点差の大きさごとの巻き添え(見る語)
        var collateralByMargin: [String: Tally] = [:]
        var keyTotal = 0
        var keyReading = 0
        var keyRejected = 0
        var keyPrevious = 0
        // 確定した文を，Zenzai を使わない変換(入力中の表示)が次から出せるか．AI の補正の結果が通常の変換の学習に回っているかを見る
        var ordinaryWrong = 0
        var ordinaryLearned = 0

        for name in order {
            guard var items = groups[name], let declared = items.firstIndex(where: { $0.role == .teach }) else { continue }
            engine.resetLearning()
            corrections.removeAll()
            for item in items where baselines[item.reading] == nil {
                baselines[item.reading] = convert(item.reading, engine: engine, fusion: fusion, corrections: corrections, settings: store)
            }
            // 直す場面を増やすため，teach の見る語が学習なしで合っていて，same に誤った文があれば，その文を teach にする
            func isRight(_ item: LearningCase) -> Bool {
                guard let text = baselines[item.reading]?.text else { return false }
                return item.focus.map(text.contains) ?? item.expected.contains(text)
            }
            let teachCount = items.filter { $0.role == .teach }.count
            if teachCount == 1, isRight(items[declared]), let wrong = items.firstIndex(where: { $0.role == .same && !isRight($0) }) {
                items[declared].role = .same
                items[wrong].role = .teach
            }
            let teach = items.first { $0.role == .teach } ?? items[declared]
            let ordinaryBefore = ordinaryConversion(teach.reading, engine: engine)
            let teaching = condition == .none ? Teaching.skipped
                : self.teach(teach, baseline: baselines[teach.reading], engine: engine, lexicon: lexicon, emoji: emoji, corrections: corrections, usesContext: settings.contextLearning)
            // teach が 2 つ以上あれば，順に直して確定する(違う場面で同じ直しがそろったときを見る)
            if teachCount > 1, condition != .none {
                for item in items.filter({ $0.role == .teach }).dropFirst() {
                    _ = self.teach(item, baseline: baselines[item.reading], engine: engine, lexicon: lexicon, emoji: emoji, corrections: corrections, usesContext: settings.contextLearning)
                }
            }
            if flushes, condition != .none { engine.flushLearning() }
            switch teaching {
            case .fixed, .confirmed:
                let committed = teach.focus ?? teach.expected[0]
                if !ordinaryBefore.contains(committed) {
                    ordinaryWrong += 1
                    if ordinaryConversion(teach.reading, engine: engine).contains(committed) { ordinaryLearned += 1 }
                }
            case .unreachable, .skipped: break
            }
            let kind: String
            var fixes: [Fix] = []
            switch teaching {
            case .fixed(let found):
                fixedGroups += 1
                fixes = found
                kind = "直した"
            case .confirmed:
                confirmedGroups += 1
                kind = "そのまま"
            case .unreachable:
                unreachableGroups += 1
                kind = "直せない"
            case .skipped:
                skippedGroups += 1
                kind = "確定なし"
            }
            margins += fixes.compactMap(\.margin)
            fixesWithoutMargin += fixes.filter { $0.margin == nil }.count
            let bucket = marginBucket(fixes.compactMap(\.margin).min())
            emit("== 組 \(name)  \(kind)" + fixes.map { "  \($0.rejected) → \($0.chosen)" + ($0.margin.map { String(format: "(点差 %.2f)", $0) } ?? "") }.joined())
            for item in items {
                guard let before = baselines[item.reading] else { continue }
                let after = convert(item.reading, engine: engine, fusion: fusion, corrections: corrections, settings: store)
                let strictBefore = item.expected.contains(before.text)
                let strictAfter = item.expected.contains(after.text)
                let focusBefore = item.focus.map(before.text.contains) ?? strictBefore
                let focusAfter = item.focus.map(after.text.contains) ?? strictAfter
                let changed = before.text != after.text
                let key = "\(item.role.rawValue)・\(kind)"
                strict[key, default: Tally()].add(before: strictBefore, after: strictAfter, changed: changed)
                focused[key, default: Tally()].add(before: focusBefore, after: focusAfter, changed: changed)
                if case .fixed = teaching {
                    if item.role == .teach {
                        if focusAfter { reproduced += 1 }
                    } else {
                        collateralByMargin[bucket, default: Tally()].add(before: focusBefore, after: focusAfter, changed: changed)
                        // 直した文節と同じ読みの文節が，学習なしの第 1 候補にあるか
                        keyTotal += 1
                        let clauses = before.clauses ?? []
                        let hits = fixes.flatMap { fix in clauses.indices.filter { clauses[$0].reading == fix.reading }.map { (fix, $0) } }
                        if !hits.isEmpty { keyReading += 1 }
                        let rejected = hits.filter { clauses[$0.1].text == $0.0.rejected }
                        if !rejected.isEmpty { keyRejected += 1 }
                        if rejected.contains(where: { ($0.1 == 0 ? nil : clauses[$0.1 - 1].text) == $0.0.previous }) { keyPrevious += 1 }
                    }
                }
                let mark = focusAfter ? (focusBefore ? "○" : "◎") : (focusBefore ? "✕" : "×")
                emit("\(mark)  \(item.role.rawValue)  \(item.reading)  → \(after.text)" + (changed ? "   前: \(before.text)" : "")
                      + (strictAfter ? "" : "   期待: \(item.expected.joined(separator: " か "))"))
            }
        }

        emit("== まとめ(条件: \(condition.rawValue))")
        emit("組: \(order.count)  直した: \(fixedGroups)  そのまま確定: \(confirmedGroups)  直せない: \(unreachableGroups)  確定なし: \(skippedGroups)")
        emit("印: ○ 合ったまま  ◎ 誤りから合った  ✕ 合っていたのに誤った  × 誤ったまま(見る語で比べる)")
        if fixedGroups > 0 {
            emit("再現(直した teach の見る語が 2 回目に合った): \(reproduced) / \(fixedGroups) (\(percent(reproduced, fixedGroups)))")
        }
        if condition.usesContext { emitLookupTime(cases: cases, engine: engine) }
        if ordinaryWrong > 0 {
            emit("Zenzai を使わない変換が誤っていて，確定したあとに合った文(見る語): \(ordinaryLearned) / \(ordinaryWrong) (\(percent(ordinaryLearned, ordinaryWrong)))")
        }
        for (title, table) in [("見る語", focused), ("文全体", strict)] {
            for key in table.keys.sorted() {
                guard let tally = table[key] else { continue }
                emit("[\(title)] \(key): 文 \(tally.total)  第 1 候補が変わった \(tally.changed) (\(percent(tally.changed, tally.total)))"
                      + "  直った \(tally.repaired) / \(tally.wrongBefore) (\(percent(tally.repaired, tally.wrongBefore)))"
                      + "  巻き添え \(tally.broken) / \(tally.rightBefore) (\(percent(tally.broken, tally.rightBefore)))")
            }
        }
        for kind in ["直した", "そのまま"] {
            var tally = Tally()
            for role in [LearningCase.Role.same, .other] { tally.add(focused["\(role.rawValue)・\(kind)"] ?? Tally()) }
            guard tally.total > 0 else { continue }
            emit("[見る語] same と other・\(kind): 直った \(tally.repaired) / \(tally.wrongBefore) (\(percent(tally.repaired, tally.wrongBefore)))"
                  + "  巻き添え \(tally.broken) / \(tally.rightBefore) (\(percent(tally.broken, tally.rightBefore)))")
        }
        if keyTotal > 0 {
            emit("鍵(直した組の same と other \(keyTotal) 文): 同じ読みの文節がある \(keyReading) (\(percent(keyReading, keyTotal)))"
                  + "  うち表記も退けた表記 \(keyRejected) (\(percent(keyRejected, keyTotal)))  うち前の文節も同じ \(keyPrevious) (\(percent(keyPrevious, keyTotal)))")
        }
        if !margins.isEmpty {
            let sorted = margins.sorted()
            let strong = sorted.filter { $0 < strongRejectionMargin }.count
            emit(String(format: "直したときの点差(選んだ表記 − 退けた表記．%d 件，求められず %d 件): 中央値 %.2f  小さい側の 10%% %.2f  大きい側の 10%% %.2f  %.1f 未満 %d 件 (%@)",
                         sorted.count, fixesWithoutMargin, sorted[sorted.count / 2], sorted[sorted.count / 10], sorted[min(sorted.count - 1, sorted.count * 9 / 10)],
                         strongRejectionMargin, strong, percent(strong, sorted.count)))
            for bucket in collateralByMargin.keys.sorted() {
                guard let tally = collateralByMargin[bucket] else { continue }
                emit("  点差 \(bucket): 直った \(tally.repaired) / \(tally.wrongBefore) (\(percent(tally.repaired, tally.wrongBefore)))"
                      + "  巻き添え \(tally.broken) / \(tally.rightBefore) (\(percent(tally.broken, tally.rightBefore)))")
            }
        }
    }

    private static func percent(_ count: Int, _ total: Int) -> String {
        total > 0 ? String(format: "%.1f%%", Double(count) / Double(total) * 100) : "—"
    }

    private static func marginBucket(_ margin: Double?) -> String {
        guard let margin else { return "なし" }
        return margin < strongRejectionMargin ? "\(strongRejectionMargin) 未満" : margin < 0 ? "\(strongRejectionMargin) から 0" : "0 以上"
    }

    /// アプリと同じ候補(SupplementedConverter．既定の設定)で読み全体を変換した第 1 候補．文ごとに新しいセッションで求める
    private static func convert(_ reading: String, engine: HajimeConverterEngine, fusion: Bool, corrections: FileCorrectionLedgerStore, settings: StaticSettings) -> Conversion {
        let base = engine.makeEvaluationSession()
        let session = SupplementedConverter(base, settings: settings, calendar: SystemCalendar(clock: { Date() }),
                                            englishTerms: EnglishTermCheck.appTerms(settings: settings), corrections: corrections)
        defer { session.endComposition() }
        if fusion { base.prepareFusion(for: reading) }
        guard let first = session.candidates(for: reading).first(where: { $0.readingCount == reading.count }) else {
            return Conversion(text: reading, clauses: nil)
        }
        let clauses = ClauseSplitter.clauses(of: first.words, reading: reading)
        guard clauses.map(\.text).joined() == first.text, clauses.reduce(0, { $0 + $1.readingCount }) == reading.count else {
            return Conversion(text: first.text, clauses: nil)
        }
        var position = 0
        return Conversion(text: first.text, clauses: clauses.map { clause in
            defer { position += clause.readingCount }
            return (String(reading.dropFirst(position).prefix(clause.readingCount)), clause.text)
        })
    }

    /// 記録が上限まであるときに，1 回の変換で記録を文に当てる時間(打鍵ごとにかかる)と，索引を作り直す時間(確定のあとの最初の打鍵でかかる)
    private static func emitLookupTime(cases: [LearningCase], engine: HajimeConverterEngine) {
        var ledger = CorrectionLedger()
        // 評価の文の字を退けた表記にして，頭の字が当たる行も入れる
        let heads = Array(Set(cases.flatMap { $0.expected.joined() })).sorted()
        for index in 0..<DefaultSettings.maximumCorrectionRecords {
            ledger.record(CorrectionRecord(source: .reselected, reading: "よみ", rejected: "\(heads[index % heads.count])\(index)", chosen: "字", previous: .word("前の")), day: 1)
        }
        let clock = ContinuousClock()
        let build = clock.measure { _ = CorrectionIndex(ledger) }
        let index = CorrectionIndex(ledger)
        var times: [Duration] = []
        for item in cases.prefix(DefaultSettings.maximumCorrectionRecords) {
            let session = engine.makeSession()
            defer { session.endComposition() }
            guard let first = session.segmentCandidates(for: item.reading).first(where: { $0.readingCount == item.reading.count }) else { continue }
            times.append(clock.measure { _ = index.corrected(first, reading: item.reading) })
        }
        guard !times.isEmpty else { return }
        times.sort()
        func microseconds(_ time: Duration) -> Double { Double(time.components.attoseconds) / 1e12 + Double(time.components.seconds) * 1e6 }
        emit(String(format: "記録が %d 行のとき: 文に当てる時間 中央値 %.0f µs・95%% %.0f µs(%d 文)  索引を作る時間 %.0f µs", ledger.records.count,
                     microseconds(times[times.count / 2]), microseconds(times[times.count * 95 / 100]), times.count, microseconds(build)))
    }

    /// Zenzai を使わずに読み全体を変換した第 1 候補(変換エンジンの学習は使う)
    private static func ordinaryConversion(_ reading: String, engine: HajimeConverterEngine) -> String {
        let session = engine.makeSession()
        defer { session.endComposition() }
        return session.segmentCandidates(for: reading).first { $0.readingCount == reading.count }?.text ?? ""
    }

    /// teach の文を打ち，Space で変換し，正解になるまで直して Enter で確定する
    private static func teach(_ item: LearningCase, baseline: Conversion?, engine: HajimeConverterEngine, lexicon: WordListLexicon,
                              emoji: any EmojiLooking, corrections: FileCorrectionLedgerStore, usesContext: Bool) -> Teaching {
        guard let keys = OperationEvaluation.typingKeys(for: item.reading) else { return .skipped }
        let driver = OperationEvaluation.Driver(engine: engine, lexicon: lexicon, presentation: DefaultSettings.settings.candidatePresentation,
                                                leftContext: nil, reranking: true, emoji: emoji, corrections: corrections, adjust: { $0.contextLearning = usesContext })
        for key in keys { driver.press(key) }
        guard driver.text == item.reading else { return .skipped }
        driver.press(KeyEvent(.space))
        let shown = driver.segments.map(\.text)
        let wasRight = item.focus.map(shown.joined().contains) ?? item.expected.contains(shown.joined())
        let reached = OperationEvaluation.reach(driver, expected: item.expected) != nil
        if !reached, !wasRight {
            // 直せなかった文は確定しない
            driver.press(KeyEvent(.escape))
            driver.press(KeyEvent(.escape))
            return .unreachable
        }
        let chosen = driver.segments.map(\.text)
        let committing = ContinuousClock().measure { driver.press(KeyEvent(.enter)) }
        // 環境変数 HAJIME_SHOW_RECORDS があるときだけ，何が記録に書かれたかを標準エラーに出す(開発用の文だけ．
        // 直しが次の文に効かない理由を調べるため)
        if ProcessInfo.processInfo.environment["HAJIME_SHOW_RECORDS"] != nil {
            let milliseconds = Double(committing.components.attoseconds) / 1e15 + Double(committing.components.seconds) * 1e3
            FileHandle.standardError.write(Data("確定 \(item.group): \(String(format: "%.1f", milliseconds)) ms \(wasRight ? "直さず" : "直した")\n".utf8))
            for row in corrections.ledger.records {
                FileHandle.standardError.write(Data("記録 \(item.group): \(row.reading) \(row.rejected)→\(row.chosen) 種類=\(row.nameKind.map { "\($0)" } ?? "なし") 出どころ=\(row.rejectedBy?.rawValue ?? "不明") 前=\(row.previous) 後=\(row.next)\n".utf8))
            }
        }
        guard !wasRight else { return .confirmed }
        return .fixed(fixes(shown: shown, chosen: chosen, item: item, baseline: baseline, engine: engine))
    }

    /// 直す前と後の文節を比べ，表記が変わった文節(見る語に掛かるものだけ)を取り出す．文節の切り方が変わったとき，
    /// 学習なしの第 1 候補の文節と Space の直後の文節が違うときは，読みが分からないので空
    private static func fixes(shown: [String], chosen: [String], item: LearningCase, baseline: Conversion?, engine: HajimeConverterEngine) -> [Fix] {
        guard shown.count == chosen.count, let clauses = baseline?.clauses, clauses.map(\.text) == shown else { return [] }
        let scorer = engine.makeEvaluationSession()
        defer { scorer.endComposition() }
        var start = 0
        var result: [Fix] = []
        for index in chosen.indices {
            let range = start..<(start + chosen[index].count)
            start = range.upperBound
            guard shown[index] != chosen[index], item.focusRange.map({ $0.overlaps(range) }) ?? true else { continue }
            let scores = scorer.scores(of: [chosen[index], shown[index]], reading: clauses[index].reading,
                                       before: chosen.prefix(index).joined(), after: chosen.dropFirst(index + 1).joined())
            let margin: Double? = if let picked = scores[0], let rejected = scores[1] { picked - rejected } else { nil }
            result.append(Fix(reading: clauses[index].reading, rejected: shown[index], chosen: chosen[index],
                              previous: index == 0 ? nil : chosen[index - 1], margin: margin))
        }
        return result
    }
}
