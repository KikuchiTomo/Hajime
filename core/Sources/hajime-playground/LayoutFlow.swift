import Foundation
import HajimeApplication
import HajimeDomain
import HajimeEngine

/// 同梱の同時打鍵・シフトの配列(ThumbShiftLayoutChoice)で，文を打つキーの列を作り，アプリと同じ入力セッションに流して，
/// 組み立て中のかなが期待どおりかを確かめる(ライブ変換は切る)．文は 1 行に 1 つのひらがな．
/// キーの列は配列の行から逆に引く: 1 つのかなを出す行を探し，同時打鍵は 20 ミリ秒の間でキーを押して離し，
/// 連続シフトはシフトのキーを押したまま文字のキーを押す．かなどうしの間は 300 ミリ秒空ける．
/// 直接打てないかなは，濁点・半濁点のキーか小さいかな(拗音)に分けて打つ．打てないかなが 1 つでもある文は「打てない」と出す
@MainActor
enum LayoutFlow {
    static func run(layout name: String, file: String, engine: AzooKeyConverterEngine, terms: (any TermDictionaryLookup)?) throws {
        guard let choice = ThumbShiftLayoutChoice(rawValue: name), let rules = choice.rules else {
            print("配列は \(ThumbShiftLayoutChoice.allCases.filter { $0.rules != nil }.map(\.rawValue).joined(separator: " / ")) から選んでください")
            return
        }
        engine.waitForReadingIndex()
        let lines = try String(contentsOfFile: file, encoding: .utf8).split(separator: "\n").map(String.init).filter { !$0.hasPrefix("#") && !$0.isEmpty }
        var settings = DefaultSettings.settings
        settings.liveConversion = false
        settings.inputStyle = .thumbShift
        settings.thumbShiftLayout = choice
        settings.jinenModel = .off
        let spellChecker = languageEvaluationLexicon()
        var failures = 0
        for reading in lines {
            let (session, _, _) = TypingEvaluation.makeSession(settings: settings, engine: engine, service: nil, terms: terms, usesFusion: false,
                                                                spellChecker: spellChecker, walksSegments: false)
            guard let plan = plan(for: reading, rules: rules) else {
                print("打てない  \(reading)")
                failures += 1
                continue
            }
            var time: UInt32 = 1000
            var marked = ""
            var committed = ""
            func apply(_ actions: [ClientAction]) {
                for action in actions {
                    if case .setMarkedText(let value) = action { marked = value.text }
                    if case .commit(let text) = action { committed += text }
                }
            }
            func event(_ name: String) -> KeyEvent {
                let key: KeyEvent.Key = switch name {
                case "space": .space
                case ChordLayout.leftThumbName, "muhenkan": .muhenkan
                case ChordLayout.rightThumbName, "henkan": .henkan
                default: .character(Character(name))
                }
                return KeyEvent(key, keyLabel: name.count == 1 ? name : nil, pressedAt: time)
            }
            for step in plan {
                if let wait = session.thumbShiftWait, wait < 300 { apply(session.resolveThumbShift()) }
                time &+= 300
                for name in step.keys {
                    time &+= 20
                    let key = event(name)
                    apply(session.handle(key, context: InputContext()).actions)
                }
                time &+= 10
                for name in step.keys.reversed() { apply(session.release(event(name))) }
            }
            if session.thumbShiftWait != nil { apply(session.resolveThumbShift()) }
            let result = marked + committed
            let ok = result == reading
            if !ok { failures += 1 }
            print("\(ok ? "一致" : "不一致")  期待[\(reading)] 出たかな[\(result)]  キー数 \(plan.reduce(0) { $0 + $1.keys.count })")
        }
        print("== \(name): 不一致または打てない \(failures) / \(lines.count)")
    }

    private struct Step {
        var keys: [String]
    }

    /// 読みを打つ打鍵の列．直接打てるかなを先頭から長く当て，無ければ濁点・半濁点・小さいかなに分ける
    private static func plan(for reading: String, rules: [ChordRule]) -> [Step]? {
        var byOutput: [String: ChordRule] = [:]
        for rule in rules where byOutput[rule.output] == nil || rule.keys.count < byOutput[rule.output]!.keys.count { byOutput[rule.output] = rule }
        var steps: [Step] = []
        func append(_ text: String) -> Bool {
            guard let rule = byOutput[text] else { return false }
            steps.append(Step(keys: rule.keys))
            return true
        }
        let characters = Array(reading)
        var index = 0
        let voiced: [Character: (Character, String)] = {
            var table: [Character: (Character, String)] = [:]
            for (plain, marked) in zip("かきくけこさしすせそたちつてとはひふへほう", "がぎぐげござじずぜぞだぢづでどばびぶべぼゔ") { table[marked] = (plain, "゛") }
            for (plain, marked) in zip("はひふへほ", "ぱぴぷぺぽ") { table[marked] = (plain, "゜") }
            return table
        }()
        while index < characters.count {
            if index + 1 < characters.count, append(String(characters[index...index + 1])) {
                index += 2
                continue
            }
            let character = characters[index]
            if append(String(character)) {
                index += 1
                continue
            }
            if let (base, mark) = voiced[character], append(String(base)), append(mark) {
                index += 1
                continue
            }
            return nil
        }
        return steps
    }
}
