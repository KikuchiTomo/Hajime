/// 0.4.4 までの Hajime IME と同期するための決まり(R-15)．
///
/// 0.4.4 までは，知らない値を既定値にして読み，読めた形で同期のファイル(hajime-sync.json)に書き戻す．そのバージョンの動きは変えられないので，
/// そのファイルには 0.4.4 が読める値だけを書き，新しい値は新しいファイル(hajime-sync-2.json)で運ぶ．
/// 中身は 0.4.4 のもので決まっている．新しいバージョンで項目を足しても，ここには足さない(知らない項目は 0.4.4 が読み飛ばす)．
/// 値や要素の種類を足したときは，下の表に足す．本物の 0.4.4 との組み合わせは tools/sync/check_old_version.sh で確かめる
enum LegacySync {
    /// 0.4.4 が読める値にする．読めない値なら nil．一覧は，読めない要素を除く
    static func readable(_ name: String, _ value: JSONValue) -> JSONValue? {
        if case .string(let text) = value, unreadableValues[name]?.contains(text) == true { return nil }
        // 既定のままの値は，0.4.4 の既定値にする．増えた既定の行などを 0.4.4 が消したことにしない
        if value == currentDefaults[name] { return defaultValue(name) }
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

    /// 0.4.4 のあとに足した項目．0.4.4 は読み飛ばすので，そのファイルには書かない
    static let addedFields: Set<String> = [
        "alphanumericSpacing", "autoClosingBrackets", "autoDirectModeInGames", "branchShrinkDelay", "checksForUpdates",
        "chordLayoutRows", "commonEnglishWordPosition", "contextLearning", "convertingArrowStyle", "dimsAgreedText",
        "englishWordCandidates", "numberFormGrouped", "otherEnglishWordMinimumLength", "otherEnglishWordPosition", "rereading",
        "rereadingDelay", "returnsToDirectInGames", "romajiTable", "romajiTableRows", "segmentEditEnterKeepsConverting",
        "showsReadingWindow", "thumbShiftKeys", "thumbShiftLayout", "thumbShiftWindow", "valueConversion",
    ]

    private static let unreadableValues: [String: Set<String>] = [
        "inputStyle": [InputStyle.thumbShift.rawValue],
        "keyboardLayout": [KeyboardLayout.onishi.rawValue, KeyboardLayout.colemakDH.rawValue, KeyboardLayout.workman.rawValue],
    ]

    /// 0.4.4 の既定値．今の既定値と違う項目だけをここで決める
    static func defaultValue(_ name: String) -> JSONValue? {
        switch name {
        case "keymap":
            return LegacyKeySettings.encode(KanjiKeyUpgrade.previous(.standard))
        case "profileRules":
            // Linux のアプリを足す前の一覧
            guard case .array(let rules)? = currentDefaults[name] else { return nil }
            return .array(rules.filter { rule in
                guard case .object(let fields) = rule, case .string(let application)? = fields["applicationPrefix"] else { return true }
                return !DefaultSettings.linuxApplications.contains(application)
            })
        default:
            return currentDefaults[name]
        }
    }

    /// 今の既定値
    static let currentDefaults: [String: JSONValue] = (try? SettingsCoding.object(of: Settings())) ?? [:]

    /// 0.4.4 が書いたまとまりの，利用者が変えたところだけを ours に当てる．
    /// written は，そのまとまりが変わる前にファイルにあった値．分からなければ，0.4.4 の既定値から変えたとみなす
    static func adopt(_ edited: [String: JSONValue], written: [String: JSONValue]?, names: [String], into ours: inout [String: JSONValue]) {
        for name in names {
            let base = written.map { $0[name] } ?? defaultValue(name)
            guard let value = edited[name] else {
                // 値が無いときに書かない項目は，無いことにも意味がある．ほかの項目が無いのは，書いた側が知らないとき
                if Settings.fieldNamesOmittedWhenNil.contains(name), written == nil || base != nil { ours[name] = nil }
                continue
            }
            ours[name] = ours[name].map { SyncThreeWay.merge(ours: $0, base: base, edited: value) } ?? value
        }
    }
}
