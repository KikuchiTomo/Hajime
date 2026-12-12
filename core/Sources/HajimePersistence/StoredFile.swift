import Foundation

/// 保存したファイルを読んだ結果．「壊れている」と「今は開けない」を分ける．
/// Windows では，ほかのプログラム(ウイルス対策やバックアップなど)が開いているあいだ，中身の正しいファイルも開けないことがある．
/// 開けなかったファイルを壊れたものと同じに扱うと，既定値や空の記録で上書きして，利用者の設定や学習を失う
enum StoredFile {
    /// ファイルを読む処理(テストで，開けないときを作るため差し替えられる)
    typealias Reader = (URL, _ maximumBytes: Int) throws -> Data

    enum Content {
        case missing
        case data(Data)
        /// 大きすぎる・ふつうのファイルでない．何度読んでも読めない
        case invalid
        /// 今は開けない．あとで読めることがあるので，上書きしない
        case unavailable
    }

    static func read(_ url: URL, maximumBytes: Int, using reader: Reader) -> Content {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        do {
            return .data(try reader(url, maximumBytes))
        } catch is ProtectedFile.TooLarge {
            return .invalid
        } catch is ProtectedFile.NotRegularFile {
            return .invalid
        } catch {
            return .unavailable
        }
    }
}
