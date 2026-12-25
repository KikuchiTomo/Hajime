import HajimeDomain

/// コマンド(hajime-ime)に見せる設定の項目と，変えてよい項目・値の決まり
public enum ControlSettingsFields {
    /// 一覧の項目(ユーザー辞書など)の中身を空にする．名前だけを見せる頼みで，登録した語を渡さないように
    public static func summary(of fields: [String: JSONValue]) -> [String: JSONValue] {
        fields.mapValues { value in
            switch value {
            case .array: .array([])
            case .object: .object([:])
            case .null, .bool, .number, .string: value
            }
        }
    }

    /// コマンドから変えてよい項目と，その値の形か．変えられるのは，1 つの値で表せて，DefaultSettings.controlReadOnlyFields に無い項目だけ
    public static func isWritable(_ name: String, _ value: JSONValue) -> Bool {
        Settings.fieldNames.contains(name) && !DefaultSettings.controlReadOnlyFields.contains(name) && value.isSingle
    }

    /// name を value にした設定．範囲の外の数は範囲に収める．変えられない項目と，使えない値なら nil．
    ///
    /// 設定のファイルを読むときは，読めない値を既定値にする．コマンドでは，打ち間違えた値で今の設定が既定値に戻らないよう断る
    public static func changing(_ name: String, to value: JSONValue, in settings: Settings) -> Settings? {
        guard isWritable(name, value), let changed = applying(value, to: name, in: settings), let stored = field(name, of: changed) else { return nil }
        if stored == value { return changed }
        // 数のほかは範囲が無いので，書いた値にならなければ使えない値
        guard case .number(let number) = value, case .number = stored else { return nil }
        // 整数の項目は，小数と大きすぎる数を読めずに既定値になる．どの数の項目も読める整数で書いた結果と比べて，範囲に収めたときと見分ける
        let whole = number.rounded(.towardZero)
        guard let limited = applying(.number(min(max(whole, Double(Int32.min)), Double(Int32.max))), to: name, in: settings) else { return nil }
        if whole == number { return limited }
        return field(name, of: limited) == stored ? changed : nil
    }

    private static func applying(_ value: JSONValue, to name: String, in settings: Settings) -> Settings? {
        guard var object = try? SettingsCoding.object(of: settings) else { return nil }
        object[name] = value
        return try? SettingsCoding.settings(from: object, keepingStateOf: settings)
    }

    private static func field(_ name: String, of settings: Settings) -> JSONValue? {
        (try? SettingsCoding.object(of: settings))?[name]
    }
}
