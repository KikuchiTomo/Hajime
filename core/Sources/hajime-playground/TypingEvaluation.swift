import Foundation
import HajimeApplication
import HajimeDomain
import HajimeEngine
import HajimePersistence

/// 読みをローマ字で 1 キーずつ打ち，アプリと同じ段取り(TypingLatencyProbe)でライブ変換を進めた結果を測る(--evaluate-typing)．
///
/// - Space を押さない測り方(既定): 打ち終えて止まったあと，Space を押さずに Enter で確定した文を期待する文と比べる．
///   打っているあいだに組み立て中の文字を出し直した回数と，前に出ていた漢字やカタカナを別の字に変えた回数(書き換え)も出す
/// - Space を押す測り方(space): 打ち終えて止まったあと Space を 1 回押し，第 1 候補がライブ変換の表示と同じか，
///   期待する文が文全体の一覧の何番目にあるか，文節ごとに期待する表記が候補の何番目にあるかを出す
///
/// 「ん」は「nn」で打つ．文ごとに新しいセッションにし，確定で学んだことは文ごとに消す．
/// 既定では，打鍵の間隔より速く済む処理を待つ時間を省く(裏の変換が届けば次のキーを打ち，打ち終えたあとの待ち時間も置かない)．
/// 裏の変換が届くまで必ず待つので(TypingLatencyProbe.quietLimit)，機械が混んでいても同じ順に進む．realTime なら実際に間隔と待ち時間を置く
@MainActor
enum TypingEvaluation {
    struct Options {
        /// 打鍵の間隔(ミリ秒)．realTime のときだけ使う
        var interval: Double
        /// realTime でないとき，裏の変換が届くのを待つ上限(ミリ秒)
        var quietLimit = TypingLatencyProbe.quietLimit
        /// 打ち終えてから Enter か Space を押すまでの待ち(ミリ秒)．設定の「ライブ変換で漢字にするまで」より短ければ止まったときの表示を待たずに押し，
        /// 「打ち間違いを見直すまで」より短ければ見直しを待たずに押す
        var pause: Double
        var realTime: Bool
        var space: Bool
        /// 一覧と文節の候補を ↓ で探す数の上限
        var candidateLimit: Int
        /// 文全体の一覧を書き出す数(--dump-list)．nil なら書き出さない
        var dumpsList: Int?
        /// 書き出すもの(--dump-parts list,segments)
        var dumpsWhole = true
        /// 読みの全体が一致する辞書の語の置き場所(--exact-words off|whole|segment|standard)
        var exactWords: ExactWordPlacement? = .standard
        var dumpsSegments = true
        /// Space のあとで届く結果(合議・候補の並べ替え)が済むまで待ってから書き出すか(--after-arrival)．処理の速さで変わらないことを確かめるのに使う
        var waitsForArrival = false
    }

    /// 打ち終えて止まったところまで進めたセッション
    @MainActor
    private final class Typed {
        let session: InputSession
        let converter: SupplementedConverter
        let probe: TypingLatencyProbe
        var marked = MarkedText.empty
        /// 組み立て中の文字を出し直した回数と，前に出ていた漢字やカタカナを別の字に変えた回数
        var updates = 0
        var rewrites = 0

        init(session: InputSession, converter: SupplementedConverter, probe: TypingLatencyProbe) {
            self.session = session
            self.converter = converter
            self.probe = probe
        }
    }

    /// アプリと同じ組み立ての入力セッション．3 つ目は合議の進み具合を見るための変換のセッション
    /// - Parameter walksSegments: Space のあと文節を 1 つずつ移って候補を見るか．見るなら，長い文のまとまりと先の枝の丸を使わない(← → が文節を 1 つずつ移る)
    static func makeSession(settings: Settings, engine: AzooKeyConverterEngine, service: ZenzaiTypoService?, terms: (any TermDictionaryLookup)?,
                            usesFusion: Bool, spellChecker: any EnglishLexicon, walksSegments: Bool, exactWords: ExactWordPlacement? = .standard)
        -> (session: InputSession, converter: SupplementedConverter, fusing: any CandidateFusing) {
        let store = StaticSettings(settings)
        let englishTerms = EnglishTerms(bundled: EnglishTermFile(url: EnglishTermCheck.bundledURL), settings: store)
        let lexicon = EnglishTermLexicon(EnglishWordListLexicon(spellChecker, words: EnglishWordFile(url: EnglishTermCheck.bundledWordsURL),
                                                                frequencies: EnglishTermCheck.frequencies), terms: englishTerms)
        let engineSession = engine.makeEvaluationSession()
        let converter = SupplementedConverter(engineSession, settings: store, calendar: SystemCalendar(clock: { Date() }), terms: terms,
                                              englishTerms: englishTerms)
        let session = InputSession(converter: converter, lexicon: lexicon, settings: store, typoService: service, branchStations: !walksSegments,
                                   groupsBranchSegments: !walksSegments, scorer: engineSession, fusing: usesFusion ? engineSession : nil,
                                   exactWords: exactWords)
        return (session, converter, engineSession)
    }

    static func run(cases: [EvaluationCase], engine: AzooKeyConverterEngine, service: ZenzaiTypoService?, terms: (any TermDictionaryLookup)?,
                    usesFusion: Bool, options: Options) {
        var settings = DefaultSettings.settings
        if !usesFusion { settings.jinenModel = .off }
        let spellChecker = languageEvaluationLexicon()
        var passed = 0, counted = 0, updates = 0, rewrites = 0, unchanged = 0
        /// 打って止まるところまで進める．presentation は Space を押したときの候補の出し方
        func type(_ item: EvaluationCase, _ keys: [KeyEvent], presentation: CandidatePresentation) -> Typed {
            var settings = settings
            settings.candidatePresentation = presentation
            let (session, converter, _) = makeSession(settings: settings, engine: engine, service: service, terms: terms, usesFusion: usesFusion,
                                                      spellChecker: spellChecker, walksSegments: options.space, exactWords: options.exactWords)
            let probe = TypingLatencyProbe(session: session, service: service, settings: settings, defers: true)
            probe.leftContext = item.leftContext ?? ""
            let typed = Typed(session: session, converter: converter, probe: probe)
            probe.observer = { actions in
                for action in actions {
                    guard case .setMarkedText(let marked) = action, marked.text != typed.marked.text else { continue }
                    if rewrote(typed.marked.text, marked.text) { typed.rewrites += 1 }
                    typed.updates += 1
                    typed.marked = marked
                }
            }
            let settles = options.pause >= settings.liveConversionDelay * 1000
            let reviews = options.pause >= settings.correctionDelay * 1000
            _ = waitFor { await deliver(keys.map(\.key), to: probe, options: options, settles: settles, reviews: reviews) }
            probe.stop()
            probe.observer = nil
            return typed
        }
        for item in cases {
            guard let keys = OperationEvaluation.typingKeys(for: item.reading, nasal: "nn") else {
                print("-  \(item.reading)  打てない文字を含むので飛ばす")
                continue
            }
            let context = item.leftContext.map { "(文脈: \($0))" } ?? ""
            let expected = "   期待: \(item.expected.joined(separator: " か "))"
            counted += 1
            if let limit = options.dumpsList {
                // 文全体の一覧と文節ごとの候補に並ぶ字を，上から limit 個まで JSON Lines で書き出す(並べ方を変えたときの順位を，変換をやり直さずに数えるため)
                var record = ListRecord(reading: item.reading, shown: "", list: [], segments: [])
                // Space を押して続きを済ませ，候補を見て回る用意をする
                func converted(_ typed: Typed) -> OperationEvaluation.Driver {
                    guard options.waitsForArrival else {
                        let driver = OperationEvaluation.Driver(session: typed.session, converter: typed.converter, marked: typed.marked)
                        driver.press(KeyEvent(.space))
                        return driver
                    }
                    typed.probe.observer = { actions in
                        for case .setMarkedText(let marked) in actions { typed.marked = marked }
                    }
                    _ = typed.probe.press(.space)
                    if record.space == nil { record.space = typed.marked.text }
                    waitFor { await typed.probe.waitUntilDone() }
                    if record.arrived == nil { record.arrived = typed.marked.text }
                    typed.probe.stop()
                    typed.probe.observer = nil
                    return OperationEvaluation.Driver(session: typed.session, converter: typed.converter, marked: typed.marked)
                }
                if options.dumpsSegments {
                    let branched = type(item, keys, presentation: .automatic)
                    record.shown = branched.marked.text
                    let driver = converted(branched)
                    record.segments = segmentLists(driver, reading: item.reading, limit: limit)
                    if options.waitsForArrival {
                        _ = branched.probe.takeCommitted()
                        _ = branched.probe.press(.enter)
                        record.committed = branched.probe.takeCommitted()
                        branched.probe.stop()
                    }
                    engine.resetLearning()
                }
                if options.dumpsWhole {
                    let listed = type(item, keys, presentation: .list)
                    record.shown = listed.marked.text
                    record.list = listTexts(converted(listed), limit: limit)
                }
                dumpList(record)
                engine.resetLearning()
                continue
            }
            if options.space {
                let typed = type(item, keys, presentation: .automatic)
                let shown = typed.marked.text
                let driver = OperationEvaluation.Driver(session: typed.session, converter: typed.converter, marked: typed.marked)
                driver.press(KeyEvent(.space))
                let first = driver.text
                let ok = item.expected.contains(first)
                if ok { passed += 1 }
                if first == shown { unchanged += 1 }
                print("\(ok ? "○" : "×")  \(item.reading)\(context)  → \(first)\(ok ? "" : expected)   Space の前: \(shown)")
                print("    文節\t" + segmentRanks(driver, expected: item.expected, limit: options.candidateLimit).joined(separator: "\t"))
                engine.resetLearning()
                let listed = type(item, keys, presentation: .list)
                let list = OperationEvaluation.Driver(session: listed.session, converter: listed.converter, marked: listed.marked)
                list.press(KeyEvent(.space))
                let (rank, seen) = listRank(list, expected: item.expected, limit: options.candidateLimit)
                print("    一覧\t\(rank.map(String.init) ?? "-")\t\(seen)")
            } else {
                let typed = type(item, keys, presentation: .automatic)
                _ = typed.probe.takeCommitted()
                _ = typed.probe.press(.enter)
                typed.probe.stop()
                let text = typed.probe.takeCommitted()
                let ok = item.expected.contains(text)
                if ok { passed += 1 }
                updates += typed.updates
                rewrites += typed.rewrites
                print("\(ok ? "○" : "×")  \(item.reading)\(context)  → \(text)\(ok ? "" : expected)   Enter の前: \(typed.marked.text)"
                      + "   表示: \(typed.updates) 回  書き換え: \(typed.rewrites) 回")
            }
            // 確定で学んだことを次の文に持ち越さない
            engine.resetLearning()
        }
        let rate = counted == 0 ? 0 : Double(passed) / Double(counted) * 100
        if options.space {
            print(String(format: "Space の第 1 候補が正解: %d / %d (%.1f%%)  Space の前の表示と同じ: %d", passed, counted, rate, unchanged))
        } else {
            print(String(format: "Space を押さずに正解: %d / %d (%.1f%%)  表示の出し直し: %d 回  書き換え: %d 回", passed, counted, rate, updates, rewrites))
        }
    }

    /// 前の表示にあった漢字やカタカナ(ひらがなと英数字でない字)が，次の表示で別の字になったか．
    /// 末尾のかなや打ちかけのローマ字が変換されるのは数えない
    private static func rewrote(_ before: String, _ after: String) -> Bool {
        let common = zip(before, after).prefix { $0 == $1 }.count
        return before.dropFirst(common).contains { character in
            !character.isASCII && !character.unicodeScalars.allSatisfy { (0x3041...0x309F).contains($0.value) || $0.value == 0x30FC }
        }
    }

    private struct ListRecord: Encodable {
        var reading: String
        var shown: String
        var list: [String]
        var segments: [ListSegment]
        /// waitsForArrival のとき: Space の直後の文，続きが済んだあとの文，確定した文
        var space: String?
        var arrived: String?
        var committed: String?
    }

    private struct ListSegment: Encodable {
        var reading: String
        var list: [String]
    }

    /// 文節ごとの読みと，↓ で並んでいる字．文節の区切りは Space を押したときのまま変えない
    private static func segmentLists(_ driver: OperationEvaluation.Driver, reading: String, limit: Int) -> [ListSegment] {
        var start = 0
        return driver.session.segmentReadingLengths.enumerated().map { index, length in
            defer { start += length }
            let slice = String(reading.dropFirst(start).prefix(length))
            guard driver.segments.indices.contains(index), driver.focus(index) != nil, let first = driver.focusedText else { return ListSegment(reading: slice, list: []) }
            var texts = [first]
            while texts.count < limit {
                driver.press(KeyEvent(.down))
                guard let text = driver.focusedText, text != first else { break }
                texts.append(text)
            }
            for _ in 1..<max(texts.count, 1) where driver.focusedText != first { driver.press(KeyEvent(.up)) }
            return ListSegment(reading: slice, list: texts)
        }
    }

    private static func dumpList(_ record: ListRecord) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
        guard let line = try? encoder.encode(record) else { return }
        print(String(decoding: line, as: UTF8.self))
    }

    /// 文全体の一覧で ↓ を押していき，並んでいる字を上から limit 個まで集める
    private static func listTexts(_ driver: OperationEvaluation.Driver, limit: Int) -> [String] {
        var texts = [driver.text]
        while texts.count < limit {
            driver.press(KeyEvent(.down))
            if driver.text == texts[0] { break }
            texts.append(driver.text)
        }
        return texts
    }

    /// 文全体の一覧で ↓ を押していき，期待する文が何番目にあるか(1 から)と，見た候補の数．limit まで見て無ければ nil
    private static func listRank(_ driver: OperationEvaluation.Driver, expected: [String], limit: Int) -> (Int?, Int) {
        let first = driver.text
        if expected.contains(first) { return (1, 1) }
        var seen = 1
        while seen < limit {
            driver.press(KeyEvent(.down))
            // 一周して先頭に戻った
            if driver.text == first { break }
            seen += 1
            if expected.contains(driver.text) { return (seen, seen) }
        }
        return (nil, seen)
    }

    /// 文節ごとに，期待する文の続きに合う候補が何番目にあるか．「番目:文節の文字」を左の文節から並べる．
    /// 文節の長さを変えると合う候補があるとき(区切りが合わない)は番目の前に「~」を付ける．長さを変えても無ければ，その文節に「×」を付けてやめる
    private static func segmentRanks(_ driver: OperationEvaluation.Driver, expected: [String], limit: Int) -> [String] {
        var result: [String] = []
        var prefix = ""
        var index = 0
        func fits() -> Bool {
            let texts = driver.segments.map(\.text)
            guard texts.indices.contains(index), driver.focusedIndex == index else { return false }
            let upTo = prefix + texts[index]
            return expected.contains { index == texts.count - 1 ? $0 == upTo : $0.hasPrefix(upTo) }
        }
        /// 注目している文節で合う候補の番目．無ければ押した分を戻して nil
        func rank() -> Int? {
            if fits() { return 1 }
            let start = driver.focusedText
            var pressed = 0
            while pressed < limit - 1 {
                driver.press(KeyEvent(.down))
                pressed += 1
                if fits() { return pressed + 1 }
                if driver.focusedText == start { break }
            }
            for _ in 0..<pressed { driver.press(KeyEvent(.up)) }
            return nil
        }
        /// 文節の長さを変えて合う候補を探す
        func resizedRank() -> Int? {
            for length in 1...OperationEvaluation.maximumResize {
                for (key, back) in [(KeyEvent.Key.left, KeyEvent.Key.right), (.right, .left)] {
                    let before = driver.text
                    for _ in 0..<length { driver.press(KeyEvent(key, modifiers: .shift)) }
                    if driver.text != before, let found = rank() { return found }
                    for _ in 0..<length { driver.press(KeyEvent(back, modifiers: .shift)) }
                }
            }
            return nil
        }
        while index < driver.segments.count {
            guard driver.focus(index) != nil else {
                result.append("×:" + driver.segments[index].text)
                break
            }
            if let found = rank() {
                result.append("\(found):" + driver.segments[index].text)
            } else if let found = resizedRank(), driver.segments.indices.contains(index) {
                result.append("~\(found):" + driver.segments[index].text)
            } else {
                result.append("×:" + (driver.segments.indices.contains(index) ? driver.segments[index].text : ""))
                break
            }
            prefix += driver.segments[index].text
            index += 1
        }
        return result
    }

    /// キーを順に届け，打ち終えたあとの待ちまで進める
    private nonisolated static func deliver(_ keys: [KeyEvent.Key], to probe: TypingLatencyProbe, options: Options, settles: Bool, reviews: Bool) async -> Bool {
        let clock = ContinuousClock()
        var due = clock.now
        for key in keys {
            if options.realTime {
                due += .milliseconds(Int(options.interval))
                try? await Task.sleep(until: due, clock: .continuous)
            }
            _ = await MainActor.run { probe.press(key) }
            if !options.realTime { await probe.waitUntilQuiet(limit: options.quietLimit) }
        }
        if options.realTime {
            try? await Task.sleep(for: .milliseconds(Int(options.pause)))
        } else if settles {
            await probe.finishPause(reviews: reviews)
        }
        return true
    }
}
