import Foundation

/// 同梱のデータのファイルを，メモリーに写さず，ファイルのまま読む．使った所だけがメモリーに載り，足りなければ OS が手放せる
enum DataFile {
    /// url をファイルのまま開く．開けないか，先に読んだ中身(data)と違えば nil(読んだあとで置き換わったとき)
    static func mapped(_ url: URL, matching data: Data) -> Data? {
        // Linux と Windows の Foundation は mappedIfSafe でも中身を全部読み込む
        #if os(Linux) || os(Windows)
        let options = Data.ReadingOptions.alwaysMapped
        #else
        let options = Data.ReadingOptions.mappedIfSafe
        #endif
        guard let mapped = try? Data(contentsOf: url, options: options), mapped.count == data.count else { return nil }
        return mapped
    }
}
