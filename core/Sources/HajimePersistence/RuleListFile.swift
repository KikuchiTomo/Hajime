import Foundation
import HajimeDomain

/// 決まりの一覧(補正の置き換え・直さない語・ローマ字・記号)を「左<タブ>右」の行のテキストで読み書きする．
/// 1 列だけの一覧(直さない語)は右を空にする．行の形を確かめるのは読み込む側(それぞれの決まりの isValid)．
/// ローマ字の一覧は 3 列目(「次の入力」)も読み書きする．Mozc のローマ字テーブルと同じ「入力<タブ>出力<タブ>次の入力」の形
public enum RuleListFile {
    public enum FileError: Error, Equatable {
        case fileTooLarge(maximumBytes: Int)
        case notText
    }

    /// 1 行．左は打つもの(打った英字・入力・読み)，右は出すもの
    public typealias Row = RuleListRow

    /// 外から来るファイルなので，大きさに上限を設ける(docs/dev/SECURITY-MODEL.md)
    public static func read(from url: URL, readsNext: Bool = false) throws -> [Row] {
        let data: Data
        do {
            data = try ProtectedFile.read(from: url, maximumBytes: DefaultSettings.maximumRuleListFileBytes)
        } catch let error as ProtectedFile.TooLarge {
            throw FileError.fileTooLarge(maximumBytes: error.maximumBytes)
        }
        guard let text = UserDictionaryFile.decode(data) else { throw FileError.notText }
        return parse(text, readsNext: readsNext)
    }

    /// 空の行と「#」で始まる行は読まない．ただし左が「#」だけの行(「#<タブ>＃」)は，記号のキーの行として読む．前後の空白は除く．3 列目は readsNext のときだけ「次の入力」として読み，それより後ろは読まない．
    /// 先頭の BOM は除く(メモ帳などが UTF-8 のファイルに付ける)．改行は LF でも CRLF でもよい
    public static func parse(_ text: String, readsNext: Bool = false) -> [Row] {
        var scalars = Substring(text).unicodeScalars
        if scalars.first == "\u{FEFF}" { scalars.removeFirst() }
        return Substring(scalars).split(whereSeparator: \.isNewline).compactMap { line in
            guard !line.hasPrefix("#") || line.hasPrefix("#\t") else { return nil }
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard let key = columns.first, !key.isEmpty else { return nil }
            return Row(key: key, value: columns.count > 1 ? columns[1] : "", next: readsNext && columns.count > 2 ? columns[2] : "")
        }
    }

    /// タブと改行は区切りに使うので，中身にあれば空白に置き換える．
    /// 左が「#」で始まる行は，読み戻すときにコメントにならないよう頭に空白を付ける(前後の空白は読むときに除く)
    public static func write(_ rows: [Row], to url: URL) throws {
        func clean(_ text: String) -> String {
            String(text.map { $0 == "\t" || $0.isNewline ? " " : $0 })
        }
        func key(_ row: Row) -> String {
            let key = clean(row.key)
            return key.hasPrefix("#") ? " " + key : key
        }
        // 3 列目(「次の入力」)は，あるときだけ書く．無い行はこれまでと同じ形になる
        let text = rows.map { row in
            if !row.next.isEmpty { return "\(key(row))\t\(clean(row.value))\t\(clean(row.next))" }
            return row.value.isEmpty ? key(row) : "\(key(row))\t\(clean(row.value))"
        }.joined(separator: "\n") + "\n"
        try Data(text.utf8).write(to: url, options: .atomic)
    }
}
