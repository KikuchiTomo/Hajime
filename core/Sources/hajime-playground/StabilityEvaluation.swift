import Foundation
import HajimeApplication
import HajimeDomain
import HajimeEngine

/// 確定せずに取り消しながら同じ文を何度も打ち，回ごとに表示が変わらないかを確かめる(--evaluate-stability)．
///
/// 文のファイルは 1 行に 1 つのローマ字(「#」で始まる行と空の行は飛ばす)．1 つの入力欄のまま，回ごとに文の順を替えて全部の文を打ち，
/// 打鍵が止まったあとの表示・Space を押した直後の表示・Space のあとの並べ替えまで済んだ表示を覚え，Esc で取り消す．
/// 同じ文で表示が 2 通り以上あった文と，Space で字が変わった文の数を出す
@MainActor
enum StabilityEvaluation {
    /// 段取りを時間でなく順で決めるとき(--stepped)に，打ち終えてから Space を押すまでに済ませること
    private enum Progress: Int, CaseIterable {
        /// 変換が届いた所まで(合議はまだ)
        case converted
        /// 合議を求め終えたが，打鍵が止まったときの表示はまだ
        case fusedBeforeSettle
        /// 打鍵が止まったときの表示は出したが，合議はまだ
        case settledBeforeFusion
        /// 打鍵が止まったときの表示も合議も済ませた
        case settled
    }

    struct Options {
        /// 時間を置かず，途中の変換を待つキーと待たずに次を打つキーを回ごとに替え，合議を終える時も順に替える．
        /// 速い PC でも遅い PC でも起こりうる順を，マシンの負荷に依らずに確かめる
        var stepped = false
        /// 打鍵の間隔(ミリ秒)．並べた順に，それぞれ rounds 回ずつ流す
        var intervals: [Double]
        var rounds: Int
        /// 打ち終えてから Space を押すまでの待ち(ミリ秒)
        var pause: Double
        /// Space のあと，並べ替えが済むのを待つ時間(ミリ秒)
        var settle: Double
        /// 打鍵が止まってから，かなの語も変換して見せるまでの待ち(秒．設定の「ライブ変換で漢字にするまで」)．nil なら既定
        var settleDelay: Double?
        /// 時間の決まり(打鍵の間隔・待ち・合議を始めるまで・入力中に Zenzai を使ってよい時間)をすべて何倍にするか．
        /// 混んでいるマシンで，速い PC と同じ段取り(どの計算がどのキーより先に終わるか)を作るために使う
        var timeScale = 1.0
        /// 打つ前に確定して学ばせる語(読みと表記)
        var learned: [(reading: String, text: String)]
        /// 回ごとに文の順を替えるか(false なら，1 つの文を続けて打つ)
        var shuffles: Bool
        /// 回ごとの表示をすべて書き出すか
        var prints: Bool
    }

    /// 1 回の表示
    private struct Shown: Hashable, Sendable {
        var typed: String
        var space: String
        var settled: String
    }

    static func run(file: String, engine: AzooKeyConverterEngine, service: (any EvaluationTypoService)?, terms: (any TermDictionaryLookup)?,
                    usesFusion: Bool, options: Options) throws {
        let lines = try String(contentsOfFile: file, encoding: .utf8).split(whereSeparator: \.isNewline)
            .map(String.init).filter { !$0.hasPrefix("#") && !$0.isEmpty }
        var settings = DefaultSettings.settings
        if !usesFusion { settings.jinenModel = .off }
        if options.stepped {
            // 時計では何も始めさせない
            settings.liveConversionDelay = 1e6
            settings.correctionDelay = 1e6
        }
        if let delay = options.settleDelay { settings.liveConversionDelay = delay }
        settings.liveConversionDelay *= options.timeScale
        settings.correctionDelay *= options.timeScale
        engine.typingBudget *= options.timeScale
        let (session, converter, _) = TypingEvaluation.makeSession(settings: settings, engine: engine, service: service, terms: terms, usesFusion: usesFusion,
                                                                   spellChecker: languageEvaluationLexicon(), walksSegments: false)
        for word in options.learned {
            guard let candidate = converter.candidates(for: word.reading).first(where: { $0.text == word.text }) else {
                print("学習: \(word.reading) に \(word.text) が無い")
                continue
            }
            converter.didCommit(candidate)
            converter.endComposition()
        }
        let probe = TypingLatencyProbe(session: session, service: service, settings: settings, defers: true)
        probe.fusionStartDelay = options.stepped ? 1e6 : probe.fusionStartDelay * options.timeScale
        var marked = ""
        probe.observer = { actions in
            for case .setMarkedText(let value) in actions { marked = value.text }
        }
        // 全部の回・全部の間隔をまとめて，文ごとに出た表示を数える
        var counts: [String: [Shown: Int]] = [:]
        for interval in options.intervals {
            for round in 0..<options.rounds {
                // 直前に打った文が回ごとに変わるように，始まりと歩幅をずらした順にする
                let order = options.shuffles ? lines.indices.sorted { ($0 * (2 * round + 1) + round) % 101 < ($1 * (2 * round + 1) + round) % 101 } : Array(lines.indices)
                for index in order {
                    let line = lines[index]
                    ZenzaiTrace.note("round \(round) interval \(interval) line \(index)")
                    let progress = Progress.allCases[round % Progress.allCases.count]
                    if options.stepped {
                        waitFor { await step(line, round: round, progress: progress, probe: probe) }
                    } else {
                        waitFor { await type(line, every: interval * options.timeScale, to: probe) }
                        waitFor { try? await Task.sleep(for: .milliseconds(Int(options.pause * options.timeScale))) }
                    }
                    let typed = marked
                    ZenzaiTrace.note("space")
                    _ = probe.press(.space)
                    let space = marked
                    if options.stepped {
                        waitFor { await probe.waitUntilQuiet(limit: 1e7) }
                    } else {
                        waitFor { try? await Task.sleep(for: .milliseconds(Int(options.settle * options.timeScale))) }
                    }
                    let shown = Shown(typed: typed, space: space, settled: marked)
                    counts[line, default: [:]][shown, default: 0] += 1
                    if options.prints {
                        print("\(round)\t\(options.stepped ? "\(progress)" : "\(interval)")\t\(shown.typed)\t\(shown.space)\t\(shown.settled)")
                        fflush(nil)
                    }
                    for _ in 0..<4 where session.isComposing { _ = probe.press(.escape) }
                    probe.stop()
                    marked = ""
                }
            }
        }
        report(lines, counts)
        // 取り消したあとの裏の推論が動いたままプロセスを終えると落ちるので，書き出してから少し待つ
        fflush(nil)
        waitFor { try? await Task.sleep(for: .seconds(2)) }
    }

    private static func report(_ lines: [String], _ counts: [String: [Shown: Int]]) {
        var unstable = 0, changed = 0, strays = 0, total = 0
        for line in lines {
            let shown = counts[line] ?? [:]
            let changes = shown.filter { $0.key.typed != $0.key.space }.values.reduce(0, +)
            changed += changes
            total += shown.values.reduce(0, +)
            guard shown.count > 1 || changes > 0 else { continue }
            if shown.count > 1 { unstable += 1 }
            strays += shown.values.reduce(0, +) - (shown.values.max() ?? 0)
            print("揺れ\t\(line)")
            for (text, count) in shown.sorted(by: { $0.value > $1.value }) {
                print("  \(count) 回\t打ったあと \(text.typed)\tSpace \(text.space)\t並べ替えのあと \(text.settled)")
            }
        }
        print("文 \(lines.count)  打った回数 \(total)  表示が 2 通り以上の文 \(unstable)  多数の表示と違った回 \(strays)  Space で字が変わった回 \(changed)")
    }

    /// 途中の変換を待つキーを回ごとに替えて打ち，progress の所まで進める
    private nonisolated static func step(_ line: String, round: Int, progress: Progress, probe: TypingLatencyProbe) async {
        for (index, character) in line.enumerated() {
            _ = await MainActor.run { probe.press(.character(character)) }
            // 0 回目は毎キー待ち，そのあとは待つキーを散らす
            if (index * 7 + round * 3) % (round % 5 + 1) == 0 { await probe.waitUntilQuiet(limit: 1e7) }
        }
        await probe.waitUntilQuiet(limit: 1e7)
        switch progress {
        case .converted: break
        case .fusedBeforeSettle: await probe.finishFusion()
        case .settledBeforeFusion: await probe.settleOnly()
        case .settled: await probe.finishPause(reviews: false)
        }
    }

    private nonisolated static func type(_ line: String, every interval: Double, to probe: TypingLatencyProbe) async {
        let clock = ContinuousClock()
        var due = clock.now
        for character in line {
            due += .microseconds(Int(interval * 1000))
            try? await Task.sleep(until: due, clock: .continuous)
            _ = await MainActor.run { probe.press(.character(character)) }
        }
    }
}
