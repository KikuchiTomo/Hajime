import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// 同梱の配列で，文を打つキーの列を配列の行から作って入力セッションに流し，組み立て中のかなが文と同じになる
@MainActor
@Suite("同梱の同時打鍵・シフトの配列の操作の流れ")
struct ChordPresetScenarioTests {
    private static let voiced: [Character: (Character, String)] = {
        var table: [Character: (Character, String)] = [:]
        for (plain, marked) in zip("かきくけこさしすせそたちつてとはひふへほ", "がぎぐげござじずぜぞだぢづでどばびぶべぼ") { table[marked] = (plain, "゛") }
        for (plain, marked) in zip("はひふへほ", "ぱぴぷぺぽ") { table[marked] = (plain, "゜") }
        return table
    }()

    /// 読みを打つキーの組の並び．直接打てるかなを先頭から長く当て，無ければ濁点・半濁点に分ける．打てなければ nil
    private static func plan(_ reading: String, _ rules: [ChordRule]) -> [[String]]? {
        var byOutput: [String: [String]] = [:]
        for rule in rules where byOutput[rule.output] == nil { byOutput[rule.output] = rule.keys }
        var steps: [[String]] = []
        let characters = Array(reading)
        var index = 0
        while index < characters.count {
            if index + 1 < characters.count, let keys = byOutput[String(characters[index...index + 1])] {
                steps.append(keys)
                index += 2
            } else if let keys = byOutput[String(characters[index])] {
                steps.append(keys)
                index += 1
            } else if let (base, mark) = voiced[characters[index]], let first = byOutput[String(base)], let second = byOutput[mark] {
                steps += [first, second]
                index += 1
            } else {
                return nil
            }
        }
        return steps
    }

    private func typed(_ reading: String, as choice: ThumbShiftLayoutChoice) throws -> String {
        var settings = Settings()
        settings.inputStyle = .thumbShift
        settings.thumbShiftLayout = choice
        settings.liveConversion = false
        let session = InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: FakeSettings(settings))
        let rules = try #require(choice.rules)
        let steps = try #require(Self.plan(reading, rules))
        var time: UInt32 = 1000
        var marked = ""
        func apply(_ actions: [ClientAction]) {
            for case .setMarkedText(let text) in actions { marked = text.text }
        }
        func event(_ name: String) -> KeyEvent {
            let key: KeyEvent.Key = switch name {
            case "space": .space
            case ChordLayout.leftThumbName: .muhenkan
            case ChordLayout.rightThumbName: .henkan
            default: .character(Character(name))
            }
            return KeyEvent(key, keyLabel: name.count == 1 ? name : nil, pressedAt: time)
        }
        for keys in steps {
            if let wait = session.thumbShiftWait, wait < 300 { apply(session.resolveThumbShift()) }
            time &+= 300
            for name in keys {
                time &+= 20
                apply(session.handle(event(name), context: InputContext()).actions)
            }
            time &+= 10
            for name in keys.reversed() { apply(session.release(event(name))) }
        }
        apply(session.resolveThumbShift())
        return marked
    }

    @Test("代表の文を打つキーの列で，正しいかなが出る", arguments: [
        (ThumbShiftLayoutChoice.shinGeta, "きょうはいいてんきですね"), (.shinGeta, "しゃしんをとりました"), (.shinGeta, "ぱんとぎゅうにゅう"),
        (.shinJIS, "きょうはいいてんきですね"), (.shinJIS, "ありがとうございます"),
        (.tron, "きょうはいいてんきですね"), (.tron, "ありがとうございます"),
        (.asuka, "きょうはいいてんきですね"), (.asuka, "ありがとうございます"),
    ])
    func typing(choice: ThumbShiftLayoutChoice, reading: String) throws {
        let result = try typed(reading, as: choice)
        #expect(result == reading)
    }
}
