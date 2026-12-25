/// 設定の画面で決まりの一覧(補正の置き換え・直さない語・ローマ字)を足す・書き換える・読み込むときの決まり．
/// 一覧の中で左(打った英字・入力)は重ならない．同じ左の決まりを足すと上書きする
public enum RuleListEditing {
    /// 決まりを足すか書き換える．replacing は書き換える前の左(新しく足すときは nil)．
    /// 書き換えた決まりは元の位置に置き，新しい決まりは末尾に足す．形が誤っているか上限を超えるなら変えずに false を返す
    @discardableResult
    public static func upsert<Rule>(_ rule: Rule, key: (Rule) -> String, isValid: (Rule) -> Bool, limit: Int,
                                    replacing oldKey: String? = nil, in rules: inout [Rule]) -> Bool {
        guard isValid(rule) else { return false }
        let newKey = key(rule)
        let keys = rules.map(key)
        let isKept = keys.map { $0 != newKey && $0 != oldKey }
        // 元の位置より前にある重なる決まりも除くので，その分だけ前に詰めた位置に置く
        let position = (keys.firstIndex { $0 == oldKey } ?? keys.firstIndex(of: newKey))
            .map { index in isKept[..<index].filter { $0 }.count }
        let remaining = zip(rules, isKept).filter(\.1).map(\.0)
        guard position != nil || remaining.count < limit else { return false }
        rules = remaining
        if let position {
            rules.insert(rule, at: position)
        } else {
            rules.append(rule)
        }
        return true
    }

    /// 読み込んだ決まりを足す．形の誤った決まりと上限を超えた決まりは足さない．足した(上書きを含む)数を返す
    public static func merge<Rule>(_ imported: [Rule], key: (Rule) -> String, isValid: (Rule) -> Bool, limit: Int, into rules: inout [Rule]) -> Int {
        imported.reduce(0) { count, rule in
            upsert(rule, key: key, isValid: isValid, limit: limit, in: &rules) ? count + 1 : count
        }
    }

    /// 置き換えの決まりの形をそろえる(打った英字は小文字で照らし合わせる)
    public static func correctionRule(typed: String, word: String) -> CorrectionRule {
        CorrectionRule(typed: typed.trimmed.lowercased(), word: word.trimmed)
    }

    /// ローマ字の行の形をそろえる(入力と「次の入力」は，打つときと同じく小文字で照らし合わせる)
    public static func romajiRule(keys: String, kana: String, next: String) -> RomajiRule {
        RomajiRule(keys: keys.trimmed.lowercased(), kana: kana.trimmed, next: next.trimmed.lowercased())
    }

    /// 「次の入力」の無い行
    public static func romajiRule(keys: String, kana: String) -> RomajiRule {
        romajiRule(keys: keys, kana: kana, next: "")
    }

    /// 直さない語は空でなく 64 文字まで
    public static func isValidException(_ word: String) -> Bool {
        !word.isEmpty && word.count <= DefaultSettings.maximumExceptionLength
    }

    /// 予測に表示しない語句として正しいか．空でなく，上限の長さ以内で，改行とタブを含まない
    public static func isValidHiddenPrediction(_ text: String) -> Bool {
        !text.isEmpty && text.count <= DefaultSettings.maximumHiddenPredictionLength && !text.contains(where: { $0.isNewline || $0 == "\t" })
    }
}
