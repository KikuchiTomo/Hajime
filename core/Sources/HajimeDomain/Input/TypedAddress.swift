/// 打ったキーの並びが，メールアドレスや URL か(R-28)．日本語のモードのまま打ったアドレスを，かなにせず打ったとおりに入れるのに使う．
///
/// 日本語の文と取り違えないよう，形がそろったものだけを見分ける．
/// - メールアドレス: 「名前@ドメイン.xx」の形(「tanaka@example.co」まで打ったところから)．「名前@場所」(「tanaka@toukyou」)は見分けない
/// - URL: 「http://」「https://」で始まるものと，「www.」で始まり先に「.xx」が続くもの
public enum TypedAddress {
    /// アドレスに使う文字か(英数字と，アドレスに現れる記号)
    public static func isAddressCharacter(_ character: Character) -> Bool {
        guard let value = character.asciiValue else { return false }
        return (0x30...0x39).contains(value) || (0x41...0x5A).contains(value) || (0x61...0x7A).contains(value) || symbols.contains(character)
    }

    /// 打ったキーの並び(アドレスに使う文字だけ)が，アドレスの形になっているか
    public static func isAddress(_ typed: String) -> Bool {
        guard typed.count <= DefaultSettings.maximumTypedAddressLength else { return false }
        let lowered = typed.lowercased()
        if schemes.contains(where: { lowered.hasPrefix($0) && lowered.count > $0.count }) { return true }
        if lowered.hasPrefix(webPrefix) { return endsWithDomain(lowered.dropFirst(webPrefix.count).prefix { $0 != "/" }) }
        let parts = typed.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, parts[0].allSatisfy({ isLetterOrDigit($0) || localSymbols.contains($0) }) else { return false }
        return parts[1].allSatisfy({ isLetterOrDigit($0) || $0 == "." || $0 == "-" }) && endsWithDomain(parts[1])
    }

    /// 「example.co」のように，名前のあとに「.」と 2 文字以上の英字が続くか．「.」で区切った部分はどれも空でない
    private static func endsWithDomain(_ host: some StringProtocol) -> Bool {
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty }), let last = labels.last else { return false }
        return last.count >= DefaultSettings.minimumTopLevelDomainLength && last.allSatisfy { $0.isASCII && $0.isLetter }
    }

    private static func isLetterOrDigit(_ character: Character) -> Bool {
        character.isASCII && (character.isLetter || character.isNumber)
    }

    private static let schemes = ["http://", "https://"]
    private static let webPrefix = "www."
    /// メールアドレスの「@」の前に使える記号
    private static let localSymbols: Set<Character> = [".", "_", "%", "+", "-"]
    /// アドレスに現れる記号
    private static let symbols: Set<Character> = [".", "_", "%", "+", "-", "@", ":", "/", "?", "=", "&", "#", "~"]
}
