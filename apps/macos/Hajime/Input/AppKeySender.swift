import AppKit
import HajimeDomain
import InputMethodKit

/// 配列の行が出したキー(Backspace・矢印・Ctrl+C など．ClientAction.sendKey)をアプリに送る．
///
/// ほかのアプリにキーを送るには，macOS の「アクセシビリティ」の許可が要る．許可が無くても打てるよう，Backspace と Enter は
/// 入力メソッドの書き込みで行う．ほかのキーを初めて使ったときに，許可を求める画面を macOS に出してもらう(1 回だけ)
@MainActor
final class AppKeySender {
    private var requestsAccess = true

    func send(_ event: KeyEvent, to client: any IMKTextInput) {
        guard !CGPreflightPostEventAccess() else { return post(event) }
        switch event.key {
        case .backspace where event.modifiers.isEmpty: deleteBackward(in: client)
        case .enter where event.modifiers.isEmpty: client.insertText("\n", replacementRange: Self.insertionPoint)
        case .character(let character) where event.modifiers.isEmpty: client.insertText(String(character), replacementRange: Self.insertionPoint)
        default:
            guard requestsAccess else { return }
            requestsAccess = false
            CGRequestPostEventAccess()
        }
    }

    private static let insertionPoint = NSRange(location: NSNotFound, length: 0)

    /// 選んでいる文字か，入力位置の前の 1 文字を消す
    private func deleteBackward(in client: any IMKTextInput) {
        let selection = client.selectedRange()
        guard selection.location != NSNotFound else { return }
        guard selection.length == 0 else { return client.insertText("", replacementRange: selection) }
        // 絵文字などは，いくつかの UTF-16 の並びで 1 文字になる
        let start = max(selection.location - DefaultSettings.maximumCharacterLength, 0)
        let before = client.attributedSubstring(from: NSRange(location: start, length: selection.location - start))?.string
        let length = before?.last.map { String($0).utf16.count } ?? 1
        guard selection.location >= length else { return }
        client.insertText("", replacementRange: NSRange(location: selection.location - length, length: length))
    }

    /// キーを押して離したことにする
    private func post(_ event: KeyEvent) {
        guard let stroke = Self.stroke(for: event) else { return }
        for isDown in [true, false] {
            guard let posted = CGEvent(keyboardEventSource: nil, virtualKey: stroke.code, keyDown: isDown) else { continue }
            posted.flags = stroke.flags
            if let text = stroke.text { posted.keyboardSetUnicodeString(stringLength: text.count, unicodeString: text) }
            posted.post(tap: .cgSessionEventTap)
        }
    }

    private struct Stroke {
        var code: CGKeyCode
        var flags: CGEventFlags = []
        /// 仮想キーで表せない文字(全角の空白など)
        var text: [UniChar]?
    }

    /// 配列の行は Windows のキーで書いてあるので，macOS で同じ働きをするキーにする(Ctrl+C → ⌘C，Home → ⌘←，Ctrl+Y → ⇧⌘Z)
    private static func stroke(for event: KeyEvent) -> Stroke? {
        typealias KeyCode = NSEventKeyTranslator.KeyCode
        var stroke: Stroke
        switch (event.key, event.modifiers.contains(.control)) {
        case (.enter, _): stroke = Stroke(code: KeyCode.returnKey)
        case (.backspace, _): stroke = Stroke(code: KeyCode.delete)
        case (.delete, _): stroke = Stroke(code: KeyCode.forwardDelete)
        case (.escape, _): stroke = Stroke(code: KeyCode.escape)
        case (.left, _): stroke = Stroke(code: KeyCode.left)
        case (.right, _): stroke = Stroke(code: KeyCode.right)
        case (.down, _): stroke = Stroke(code: KeyCode.down)
        case (.up, _): stroke = Stroke(code: KeyCode.up)
        case (.pageUp, _): stroke = Stroke(code: KeyCode.pageUp)
        case (.pageDown, _): stroke = Stroke(code: KeyCode.pageDown)
        case (.home, false): stroke = Stroke(code: KeyCode.left, flags: .maskCommand)
        case (.end, false): stroke = Stroke(code: KeyCode.right, flags: .maskCommand)
        case (.home, true): stroke = Stroke(code: KeyCode.up, flags: .maskCommand)
        case (.end, true): stroke = Stroke(code: KeyCode.down, flags: .maskCommand)
        case (.character("y"), true): stroke = Stroke(code: 6, flags: [.maskCommand, .maskShift])
        case (.character(let character), true):
            guard let code = letterCodes[character] else { return nil }
            stroke = Stroke(code: code, flags: .maskCommand)
        case (.character(let character), false): stroke = Stroke(code: 0, text: Array(String(character).utf16))
        default: return nil
        }
        if event.modifiers.contains(.shift) { stroke.flags.insert(.maskShift) }
        return stroke
    }

    /// 配列の行で Ctrl と組み合わせる英字の仮想キー
    private static let letterCodes: [Character: CGKeyCode] = ["a": 0, "s": 1, "z": 6, "x": 7, "c": 8, "v": 9]
}
