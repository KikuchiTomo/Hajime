/// 0.4.4 までの Hajime IME と同期するための決まり(R-15)．
///
/// 0.4.4 までは，知らない値を既定値にして読み，読めた形で同期のファイル(hajime-sync.json)に書き戻す．そのバージョンの動きは変えられないので，
/// そのファイルには 0.4.4 が読める値だけを書き，新しい値は新しいファイル(hajime-sync-2.json)で運ぶ．
/// 中身は 0.4.4 のもので決まっている．新しいバージョンで項目を足しても，ここには足さない(知らない項目は 0.4.4 が読み飛ばす)．
/// 値や要素の種類を足したときは，下の表に足す．既定値を変えても，何も足さない(0.4.4 の既定値は LegacyDefaults)．本物の 0.4.4 との組み合わせは tools/sync/check_old_version.sh で確かめる
enum LegacySync {
    /// 0.4.4 が読める値にする．読めない値なら nil．一覧は，読めない要素を除く
    static func readable(_ name: String, _ value: JSONValue) -> JSONValue? {
        if case .string(let text) = value, unreadableValues[name]?.contains(text) == true { return nil }
        guard case .array(let elements) = value else { return value }
        return .array(elements.compactMap { element in
            guard case .object(var fields) = element else { return element }
            switch name {
            case "customThemes":
                fields["textDetail"] = nil
            case "customRomaji":
                // 「次の入力」を落とすと，続きの文字が消える別の決まりになる
                if fields["next"] != nil { return nil }
            case "symbolRules":
                if fields["kind"] == .string("key") { return nil }
            case "macros":
                if let key = fields["shortcut"], !isReadableKey(key) { fields["shortcut"] = nil }
            case "keymap":
                // 0.4.4 は読めない行もそのまま残すが，表をひな形に戻すと消す．0.4.4 に見えない行を，消したことにしない
                if let key = fields["key"], !isReadableKey(key) { return nil }
                if case .string(let command)? = fields["command"], unreadableCommands.contains(command) { return nil }
            default: break
            }
            return .object(fields)
        })
    }

    private static let unreadableCommands = Set([KeymapCommand.thumbShiftStyle, .revertSuggestion, .kanjiPalette].map(\.rawValue))

    private static func isReadableKey(_ value: JSONValue) -> Bool {
        guard case .string(let notation) = value, let stroke = KeyStroke(notation: notation) else { return true }
        if case .function(let number) = stroke.key { return number <= 20 }
        return !stroke.isSolo
    }

    /// 0.4.4 が知っている項目か．知らない項目は 0.4.4 が読み飛ばすので，そのファイルには書かない
    static func knows(_ name: String) -> Bool {
        LegacyDefaults.values[name] != nil || Settings.fieldNamesOmittedWhenNil.contains(name)
    }

    private static let unreadableValues: [String: Set<String>] = [
        "inputStyle": [InputStyle.thumbShift.rawValue],
        "keyboardLayout": [KeyboardLayout.onishi.rawValue, KeyboardLayout.colemakDH.rawValue, KeyboardLayout.workman.rawValue,
                           KeyboardLayout.tomisuke.rawValue],
    ]

    /// 今の既定値
    static let currentDefaults: [String: JSONValue] = (try? SettingsCoding.object(of: Settings())) ?? [:]

    /// 最後にやり取りしたときの，同じ時刻の 2 つの値．どちらの側も，ここから変わった項目だけを利用者の変更とみなす．
    /// まだやり取りしていなければ，それぞれの版の既定値から変えたとみなす．既定値は版ごとに違うので，値どうしは直に比べない
    struct Exchange: Sendable, Equatable, Codable {
        /// 0.4.4 のファイルの値
        var file: [String: JSONValue]
        /// この PC の値
        var own: [String: JSONValue]

        static let defaults = Exchange(file: LegacyDefaults.values, own: currentDefaults)
    }

    /// 0.4.4 の側で変えたところだけを ours に当てる
    static func adopt(_ edited: [String: JSONValue], since last: Exchange, names: [String], into ours: inout [String: JSONValue]) {
        for name in names {
            let base = last.file[name]
            guard let value = edited[name] else {
                // 値が無いときに書かない項目は，無いことにも意味がある．ほかの項目が無いのは，書いた側が知らないとき
                if Settings.fieldNamesOmittedWhenNil.contains(name), base != nil { ours[name] = nil }
                continue
            }
            ours[name] = ours[name].map { SyncThreeWay.merge(ours: $0, base: base, edited: value) } ?? value
        }
    }

    /// 0.4.4 のファイルの値 file に，この PC で変えたところだけを当てた値．0.4.4 が読めない値にした項目は，前の値のままにする
    static func updated(_ file: [String: JSONValue], with own: [String: JSONValue], since last: Exchange, names: [String]) -> [String: JSONValue] {
        var result = file
        for name in names where knows(name) && own[name] != last.own[name] {
            guard let value = own[name] else {
                result[name] = nil
                continue
            }
            guard let edited = readable(name, value) else { continue }
            let base = last.own[name].flatMap { readable(name, $0) }
            result[name] = result[name].map { SyncThreeWay.merge(ours: $0, base: base, edited: edited) } ?? edited
        }
        return result
    }
}
