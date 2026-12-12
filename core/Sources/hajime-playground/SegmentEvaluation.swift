import Foundation
import HajimeApplication
import HajimeDomain
import HajimeEngine

/// Space の直後の文節の区切りを書き出す(区切りの質を測るもとになる)．
///
/// 読みを打って Space で変換し，アプリと同じ InputSession が出した文節を，読みの長さと一緒に 1 行に書く．
/// 区切りの位置を読みで持つので，期待する文と違う変換になった文でも，区切りが語の途中にあるかを調べられる．
/// 出力は「記号<TAB>読み<TAB>期待する文<TAB>文節(｜で区切る)<TAB>文節ごとの読みの長さ(, で区切る)<TAB>Space にかかった時間(ミリ秒)」．
/// 記号は ○(期待する文と同じ)・×(違う)・-(打てない文字を含む)
/// - settles: Space に続く処理(文節ごとの候補を求める・並べ替える)を済ませたあとの文節も比べる(S 行．同じなら =)
/// - resizes: 文節ごとに ⇧← で 1 文字縮めたあとと，⇧→ で元の長さに戻したあとの文節も書く(R 行)．
///   文節を選び直す操作で，区切りが元に戻るか，後ろの文節が崩れないかを見る
/// - dumpsWords: 区切りのもとになった語の並びも書く(W 行)．replay で，変換をやり直さずに区切りだけを求め直せる
/// - live: ライブ変換で打ち，Space の前に見えていた文も書く(L 行)．途中の表示と Space のあとが食い違う文を見る
@MainActor
enum SegmentEvaluation {
    static func run(cases: [EvaluationCase], engine: AzooKeyConverterEngine, resizes: Bool, live: Bool, settles: Bool, dumpsWords: Bool, emoji: any EmojiLooking) {
        let lexicon = WordListLexicon()
        for item in cases {
            let expected = item.expected.joined(separator: "|")
            guard let keys = OperationEvaluation.typingKeys(for: item.reading) else {
                print("-\t\(item.reading)\t\(expected)\t\t")
                continue
            }
            let driver = OperationEvaluation.Driver(engine: engine, lexicon: lexicon, presentation: .automatic, leftContext: item.leftContext,
                                                    reranking: true, emoji: emoji, live: live) { _ in }
            for key in keys { driver.press(key) }
            let shown = driver.text
            // Space を押した直後に見える文節を書く．続く処理(文節ごとの候補を求める・並べ替える)は区切りを変えないはずなので，
            // settles のときだけ済ませて，変わった文に S 行を足す(1 文に数秒かかる)
            let clock = ContinuousClock()
            var first = ""
            let spaceTime = clock.measure {
                driver.press(KeyEvent(.space), follows: false)
                first = describe(driver)
            }
            let mark = item.expected.contains(driver.text) ? "○" : "×"
            print("\(mark)\t\(item.reading)\t\(expected)\t\(first)\t\(milliseconds(spaceTime))")
            if dumpsWords {
                // 区切りのもとになった語の並び(文全体の第 1 候補の語と，Zenzai を使わない変換の語)．replay で区切りだけを求め直すのに使う
                let sentence = driver.converter.candidates(for: item.reading).first { $0.readingCount == item.reading.count }
                print("W\t\(item.reading)\t\(encode(sentence?.words ?? []))\t\(encode(driver.converter.segmentationWords(for: item.reading)))")
            }
            if settles || resizes {
                let followTime = clock.measure { driver.follow() }
                if settles { print("S\t\(item.reading)\t\(describe(driver) == first ? "=" : describe(driver))\t\(milliseconds(followTime))") }
            }
            if live { print("L\t\(item.reading)\t\(shown)") }
            guard resizes else { continue }
            let count = driver.segments.count
            for index in 0..<count {
                guard driver.focus(index) != nil, driver.session.segmentReadingLengths.indices.contains(index),
                      driver.session.segmentReadingLengths[index] > 1 else { continue }
                driver.press(KeyEvent(.left, modifiers: .shift))
                let shorter = describe(driver)
                driver.press(KeyEvent(.right, modifiers: .shift))
                print("R\t\(item.reading)\t\(index)\t\(shorter)\t\(describe(driver))")
                // 文節の数が変わったら，後ろの文節の番号が合わなくなるのでやめる
                if driver.segments.count != count { break }
            }
        }
    }

    /// 書き出した語の並び(W 行)から，文節の区切りだけを求め直す．変換をやり直さないので，区切りの決まり(ClauseSplitter)を変えたあと
    /// 全部の文をすぐに測り直せる．区切りの決め方は LatticeBuilder.clausePlan と同じ(文の語の並びで分け，語の途中で切れていれば
    /// Zenzai を使わない変換の語の並びで分ける)．語の並びで分けられない文(文節が 1 つ)は，書き出したときの区切りのままにする
    static func replay(file: String) throws {
        var rows: [String: [String]] = [:]
        var order: [String] = []
        for line in try String(contentsOfFile: file, encoding: .utf8).split(whereSeparator: \.isNewline) {
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard columns.count >= 4 else { continue }
            if columns[0] == "○" || columns[0] == "×", columns.count >= 5 {
                rows[columns[1]] = columns
                order.append(columns[1])
            } else if columns[0] == "W", let row = rows[columns[1]] {
                let reading = columns[1]
                let sentence = decode(columns[2]), plain = decode(columns[3])
                let text = row[3].replacingOccurrences(of: "｜", with: "")
                var clauses = ClauseSplitter.clauses(of: sentence, reading: reading)
                let boundaries = Set(plain.reduce(into: [Int]()) { $0.append(($0.last ?? 0) + $1.readingCount) })
                var position = 0
                var suspicious: [Int] = []
                for (clause, next) in zip(clauses, clauses.dropFirst()) {
                    position += clause.readingCount
                    if SegmentSplitter.cutsWord(before: clause.text, after: next.text) { suspicious.append(position) }
                }
                let valid = clauses.count > 1 && clauses.reduce(0) { $0 + $1.readingCount } == reading.count
                    && clauses.map(\.text).joined() == text && suspicious.allSatisfy(boundaries.contains)
                if !valid {
                    clauses = ClauseSplitter.clauses(of: plain, reading: reading)
                    guard clauses.count > 1, clauses.reduce(0, { $0 + $1.readingCount }) == reading.count else {
                        print(row.joined(separator: "\t"))
                        continue
                    }
                    // 字は割り当て直さない(区切りの位置だけを比べる)．読みをそのまま見せる
                    var start = 0
                    clauses = clauses.map { clause in
                        defer { start += clause.readingCount }
                        return ClauseSplitter.Clause(text: String(reading.dropFirst(start).prefix(clause.readingCount)), readingCount: clause.readingCount)
                    }
                }
                print("\(row[0])\t\(reading)\t\(row[2])\t\(clauses.map(\.text).joined(separator: "｜"))\t\(clauses.map { String($0.readingCount) }.joined(separator: ","))")
            }
        }
    }

    /// 語の並びを 1 列に書く．語は「字 U+001F 読みの長さ U+001F 印」，語のあいだは U+001E
    private static func encode(_ words: [Candidate.Word]) -> String {
        words.map { word in
            let flags = [word.startsWithParticle, word.endsWithParticle, word.startsWithNoun, word.startsWithPredicate, word.startsWithConjunctiveParticle,
                         word.endsWithSentenceFinalParticle, word.isFunctionWord, word.isCommonNoun, word.endsWithSokuon].map { $0 ? "1" : "0" }.joined()
            return "\(word.text)\u{1F}\(word.readingCount)\u{1F}\(flags)"
        }.joined(separator: "\u{1E}")
    }

    private static func decode(_ column: String) -> [Candidate.Word] {
        column.split(separator: "\u{1E}").compactMap { item in
            let parts = item.split(separator: "\u{1F}", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 3, let count = Int(parts[1]) else { return nil }
            let flags = parts[2].map { $0 == "1" }
            guard flags.count == 9 else { return nil }
            return Candidate.Word(text: parts[0], readingCount: count, startsWithParticle: flags[0], endsWithParticle: flags[1], startsWithNoun: flags[2],
                                  startsWithPredicate: flags[3], startsWithConjunctiveParticle: flags[4], endsWithSentenceFinalParticle: flags[5],
                                  isFunctionWord: flags[6], isCommonNoun: flags[7], endsWithSokuon: flags[8])
        }
    }

    private static func milliseconds(_ duration: Duration) -> Int {
        Int(duration.components.seconds * 1000 + duration.components.attoseconds / 1_000_000_000_000_000)
    }

    /// 文節(｜で区切る)と，文節ごとの読みの長さ(, で区切る)
    private static func describe(_ driver: OperationEvaluation.Driver) -> String {
        driver.segments.map(\.text).joined(separator: "｜") + "\t" + driver.session.segmentReadingLengths.map(String.init).joined(separator: ",")
    }
}
