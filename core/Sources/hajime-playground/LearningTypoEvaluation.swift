import Foundation
import HajimeApplication
import HajimeDomain
import HajimeEngine
import HajimePersistence

/// 確定した入力が，そのあとの変換と予測のどこに出るか(--evaluate-learning-typos)．打ち間違えたまま確定した文と，覚えてほしい文を分けて数える．
/// 1 行は 種類(typo・useful)，打つ読み，正しい読み(typo)か選ぶ表記(useful．無ければ空)のタブ区切り．行ごとに学習を消し，
/// アプリと同じ入力セッションで Space で変換して確定してから，読みを前から 1 字ずつ伸ばした予測と，同じ読み・正しい読みの変換を見る．
/// 出力には打った文が入るので，手元にだけ置く
@MainActor
enum LearningTypoEvaluation {
    private struct Item {
        var isTypo: Bool
        var reading: String
        var other: String
    }

    static func run(file: String, engine: AzooKeyConverterEngine, emoji: any EmojiLooking, commits: Int) throws {
        engine.waitsForModels = true
        engine.waitForReadingIndex()
        let settings = DefaultSettings.settings.usingPassedModels()
        engine.apply(settings)
        let corrections = FileCorrectionLedgerStore(
            fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("hajime-learning-typos-\(UUID().uuidString)"), settings: StaticSettings(settings))
        let lexicon = WordListLexicon()
        var learned: [Bool: Int] = [:], predicted: [Bool: Int] = [:], first: [Bool: Int] = [:], total: [Bool: Int] = [:]
        for line in try String(contentsOfFile: file, encoding: .utf8).split(separator: "\n") {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            if fields.count == 4, fields[0] == "seen" {
                seen(reading: fields[1], shown: fields[2], chosen: fields[3], engine: engine, emoji: emoji, settings: settings)
                continue
            }
            guard fields.count >= 2, let keys = OperationEvaluation.typingKeys(for: fields[1], nasal: "nn") else { continue }
            let item = Item(isTypo: fields[0] == "typo", reading: fields[1], other: fields.count > 2 ? fields[2] : "")
            engine.resetLearning()
            corrections.removeAll()
            let right = item.isTypo ? conversions(of: item.other, engine: engine, corrections: corrections, settings: settings) : []
            var committed = ""
            for _ in 0..<commits {
                let driver = OperationEvaluation.Driver(engine: engine, lexicon: lexicon, presentation: .automatic, leftContext: nil, reranking: true, emoji: emoji,
                                                        corrections: corrections, adjust: { _ in })
                for key in keys { driver.press(key) }
                driver.press(KeyEvent(.space))
                if !item.isTypo, !item.other.isEmpty { _ = OperationEvaluation.reach(driver, expected: [item.other]) }
                committed = driver.text
                driver.press(KeyEvent(.enter))
            }
            engine.flushLearning()
            let phrases = engine.learnedPhrases().map(\.text)
            // 予測が最初に出た読みの長さと，そのときの順位(履歴を先に出す設定の並び)
            var shown: (length: Int, rank: Int)?
            for length in 1..<max(item.reading.count, 2) where shown == nil {
                let session = engine.makeEvaluationSession()
                defer { session.endComposition() }
                let found = session.predictions(for: String(item.reading.prefix(length)))
                let ordered = found.filter(\.isLearned) + found.filter { !$0.isLearned }
                if let rank = ordered.firstIndex(where: { $0.text == committed }) { shown = (length, rank + 1) }
            }
            let same = conversions(of: item.reading, engine: engine, corrections: corrections, settings: settings)
            let after = item.isTypo ? conversions(of: item.other, engine: engine, corrections: corrections, settings: settings) : []
            total[item.isTypo, default: 0] += 1
            if phrases.contains(committed) { learned[item.isTypo, default: 0] += 1 }
            if shown != nil { predicted[item.isTypo, default: 0] += 1 }
            if same.first == committed { first[item.isTypo, default: 0] += 1 }
            print("\(fields[0])\t\(item.reading)\t確定 \(committed)\t覚えた \(phrases.isEmpty ? "なし" : phrases.joined(separator: "/"))"
                + "\t予測 \(shown.map { "\($0.length) 字目で \($0.rank) 番目" } ?? "出ない")\t同じ読み \(rank(of: committed, in: same))"
                + (item.isTypo ? "\t正しい読み \(rank(of: committed, in: after))\(right.first == after.first ? "" : " 第 1 候補が変わった")" : ""))
        }
        for isTypo in [true, false] {
            print("\(isTypo ? "打ち間違い" : "覚えてほしい文") \(total[isTypo] ?? 0): 学習に入った \(learned[isTypo] ?? 0)  予測に出た \(predicted[isTypo] ?? 0)"
                + "  同じ読みの第 1 候補 \(first[isTypo] ?? 0)")
        }
    }

    /// 種類が seen の行(読み，見ただけの表記，選んだ表記)．見ただけで窓を閉じてから，選び直して確定し，記録のファイルを読み直して，次に先に出る表記を見る
    private static func seen(reading: String, shown: String, chosen: String, engine: AzooKeyConverterEngine, emoji: any EmojiLooking, settings: Settings) {
        guard let keys = OperationEvaluation.typingKeys(for: reading, nasal: "nn") else { return }
        engine.resetLearning()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-learning-seen-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: url) }
        func store() -> FileCorrectionLedgerStore { FileCorrectionLedgerStore(fileURL: url, settings: StaticSettings(settings)) }
        /// 打って変換し，target に選び直す．選べたか
        func select(_ target: String, _ corrections: FileCorrectionLedgerStore) -> (driver: OperationEvaluation.Driver, first: String, reached: Bool) {
            let driver = OperationEvaluation.Driver(engine: engine, lexicon: WordListLexicon(), presentation: .automatic, leftContext: nil, reranking: true, emoji: emoji,
                                                    corrections: corrections, adjust: { _ in })
            for key in keys { driver.press(key) }
            driver.press(KeyEvent(.space))
            let first = driver.text
            return (driver, first, OperationEvaluation.reach(driver, expected: [target]) != nil)
        }
        func rows(_ corrections: FileCorrectionLedgerStore) -> String {
            corrections.ledger.records.map { "\($0.reading) \($0.rejected)→\($0.chosen)" }.joined(separator: "/")
        }
        let before = store()
        let looked = select(shown, before)
        _ = looked.driver.session.deactivate()
        before.flush()
        let left = rows(before)
        let picked = select(chosen, before)
        picked.driver.press(KeyEvent(.enter))
        before.flush()
        engine.flushLearning()
        // 起動し直したのと同じに，ファイルから読み直す
        let restarted = store()
        let next = select(chosen, restarted)
        print("seen\t\(reading)\t初めの第 1 候補 \(looked.first)\t見ただけの記録 \(left.isEmpty ? "なし" : left)\t選んだあとの記録 \(rows(restarted))"
            + "\t読み直したあとの第 1 候補 \(next.first)\(looked.reached && picked.reached ? "" : "(選べない候補がある)")")
    }

    private static func rank(of text: String, in list: [String]) -> String { list.firstIndex(of: text).map { "\($0 + 1) 番目" } ?? "出ない" }

    /// 読み全体を変換した候補(アプリと同じ補う候補と，直した変換の記録を使う)
    private static func conversions(of reading: String, engine: AzooKeyConverterEngine, corrections: FileCorrectionLedgerStore, settings: Settings) -> [String] {
        let session = SupplementedConverter(engine.makeEvaluationSession(), settings: StaticSettings(settings), calendar: SystemCalendar(clock: { Date() }),
                                            corrections: corrections)
        defer { session.endComposition() }
        return session.candidates(for: reading).filter { $0.readingCount == reading.count }.map(\.text)
    }
}
