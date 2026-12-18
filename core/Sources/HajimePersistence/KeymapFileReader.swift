import Foundation
import HajimeDomain

/// キー設定の表のファイルを読む(形式は KeymapFile の説明)
public enum KeymapFileReader {
    /// 外から来るファイルなので大きさに上限を設ける(docs/dev/SECURITY-MODEL.md)．
    /// 文字コードは，BOM 付きの UTF-16 と UTF-8，どちらでもなければ Shift_JIS
    public static func read(from url: URL) throws -> KeymapFile {
        let data: Data
        do {
            data = try ProtectedFile.read(from: url, maximumBytes: DefaultSettings.maximumRuleListFileBytes)
        } catch let error as ProtectedFile.TooLarge {
            throw RuleListFile.FileError.fileTooLarge(maximumBytes: error.maximumBytes)
        }
        guard let text = UserDictionaryFile.decode(data) ?? String(data: data, encoding: .shiftJIS) else { throw RuleListFile.FileError.notText }
        return KeymapFile.read(text)
    }

    /// 表をファイルに書く．同じ名前のファイルがあれば置き換える
    public static func write(_ keymap: Keymap, to url: URL) throws {
        try Data(KeymapFile.text(for: keymap).utf8).write(to: url, options: .atomic)
    }
}
