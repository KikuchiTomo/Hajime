/// あとから足した標準のアプリ(Linux のアプリと DefaultSettings.addedProfileRules)を，バージョン 23 までに保存した除外設定の一覧にも足す(SettingsSchema のバージョン 23 → 24)．
///
/// - 一覧の後ろに足す．先にある決まりが優先するので，利用者の決めた扱いは変わらない
/// - 利用者の決まりが当たるアプリと，利用者が消した前の標準のアプリに当たるものには足さない
/// - 前の標準のアプリが 1 つも残っていない一覧には足さない(標準のアプリを全部消した人の一覧に戻さない)
/// - 一覧を書いていない設定は，読むときに今の標準の一覧になる
enum ProfileRulesUpgrade {
    static func upgrade(_ object: inout [String: JSONValue]) {
        guard case .array(var rows)? = object["profileRules"] else { return }
        let rules = rows.compactMap { LegacyKeySettings.decode(ProfileRule.self, from: $0) }
        let previous = Set(DefaultSettings.terminalRules + DefaultSettings.programmingRules)
        guard rules.contains(where: previous.contains) else { return }
        // 比べるのは，利用者の決まりと，利用者が消した前の標準だけ．残っている前の標準とは，名前の前が同じでも(code.exe と code)並べて持つ
        let decided = rules.filter { !previous.contains($0) } + previous.filter { !rules.contains($0) }
        let additions = DefaultSettings.linuxTerminalRules + DefaultSettings.linuxProgrammingRules + DefaultSettings.addedProfileRules
        for added in additions where !decided.contains(where: { overlaps($0, added) }) {
            guard let value = LegacyKeySettings.encode(added) else { continue }
            // 読めない行(新しいバージョンの扱いなど)も残すため，JSON のまま足す
            rows.append(value)
        }
        object["profileRules"] = .array(rows)
    }

    /// 同じアプリに当たることがあるか(決まりは名前の前方一致．大文字と小文字は区別しない)
    private static func overlaps(_ rule: ProfileRule, _ added: ProfileRule) -> Bool {
        let saved = rule.applicationPrefix.lowercased(), new = added.applicationPrefix.lowercased()
        return new.hasPrefix(saved) || saved.hasPrefix(new)
    }
}
