/// 再変換で変換し直せる文字か．かなも漢字も無い文字(コードの一部，英単語，数字)は変換し直さず，再変換のキーをアプリに渡す
/// (Ctrl+Shift+R は，エディタやブラウザーのショートカットと重なるため)
public enum ReconvertibleText {
    public static func contains(_ text: String) -> Bool {
        text.contains { character in
            // 「・」は英字の名前の区切りにも使うので数えない
            character != "・" && (WordLanguageJudge.isJapanese(character) || "々〆".contains(character) || isHalfwidthKana(character))
        }
    }

    private static func isHalfwidthKana(_ character: Character) -> Bool {
        character.unicodeScalars.contains { (0xFF66...0xFF9D).contains($0.value) }
    }
}
