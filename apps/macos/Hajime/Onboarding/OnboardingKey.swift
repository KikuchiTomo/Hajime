import AppKit
import HajimeDomain

/// 場面のキーの名前(pages.json の key)と，押されたキーを比べる．文字のキーのほかはキーの番号で見分ける
enum OnboardingKey: UInt16 {
    case enter = 36
    case tab = 48
    case space = 49
    case backspace = 51
    case escape = 53
    case capsLock = 57
    case keypadEnter = 76
    case f6 = 97
    case f7 = 98
    case f8 = 100
    case f9 = 101
    case eisu = 102
    case kana = 104
    case f10 = 109
    case home = 115
    case delete = 117
    case end = 119
    case left = 123
    case right = 124
    case down = 125
    case up = 126

    private static func keys(named name: String, single: Bool) -> [OnboardingKey]? {
        switch name {
        case "Enter": [.enter, .keypadEnter]
        case "Tab": [.tab]
        case "Space", " ": [.space]
        case "Backspace": [.backspace]
        // Mac の delete キーは Backspace．どちらでもよい
        case "Delete": [.delete, .backspace]
        case "Esc": [.escape]
        case "CapsLock": [.capsLock]
        // 1 つのキーで切り替えるときは，英数キーでもかなキーでもよい
        case "toJa": single ? [.kana, .eisu] : [.kana]
        case "toEn": single ? [.kana, .eisu] : [.eisu]
        case "HZ": [.kana, .eisu]
        case "Home": [.home]
        case "End": [.end]
        case "Left": [.left]
        case "Right": [.right]
        case "Up": [.up]
        case "Down": [.down]
        case "F6": [.f6]
        case "F7": [.f7]
        case "F8": [.f8]
        case "F9": [.f9]
        case "F10": [.f10]
        default: nil
        }
    }

    private static let modifiers: [(name: String, flag: NSEvent.ModifierFlags)] = [("Ctrl", .control), ("Opt", .option), ("Shift", .shift)]

    /// frame で待っているキーが押されたか．single は，入力モードを 1 つのキーで切り替えるか
    static func matches(_ frame: OnboardingFrame, event: NSEvent, single: Bool) -> Bool {
        if let typed = frame.typed { return event.type == .keyDown && isKey(typed, event, single: single) }
        guard let last = frame.keys.last, isKey(last, event, single: single) else { return false }
        return modifiers.allSatisfy { name, flag in
            // 記号や大文字を打つための Shift は，押していてもよい
            event.modifierFlags.contains(flag) == frame.keys.contains(name) || (flag == .shift && !frame.keys.contains(name))
        }
    }

    private static func isKey(_ name: String, _ event: NSEvent, single: Bool) -> Bool {
        if let keys = keys(named: name, single: single) {
            guard let pressed = OnboardingKey(rawValue: event.keyCode), keys.contains(pressed) else { return false }
            // CapsLock は修飾キーなので，押したことが flagsChanged で届く
            return event.type == (pressed == .capsLock ? .flagsChanged : .keyDown)
        }
        guard event.type == .keyDown else { return false }
        // かなや「•」のような，キーから決められない字は，どのキーでも進める
        guard name.allSatisfy(\.isASCII) else { return true }
        let typed = [event.characters, event.charactersIgnoringModifiers, event.characters(byApplyingModifiers: [])]
        return typed.contains { $0?.lowercased() == name.lowercased() }
    }
}
