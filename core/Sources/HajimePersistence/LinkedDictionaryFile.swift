import Foundation
import HajimeApplication
import HajimeDomain

/// リンクした辞書のファイルを読む．ファイルは利用者が管理するもので，Hajime IME は読むだけで書き換えない．
/// 形式とパーサーはユーザー辞書のインポート(UserDictionaryFile)と同じ．
/// 外から来るファイルなので，パスとサイズを確認してから読む(docs/dev/SECURITY-MODEL.md)．
/// 呼ばれたスレッドでそのまま読む．メインスレッドの外から呼び，時間の上限で待つのをやめるのは LinkedDictionaries が受け持つ
public struct LinkedDictionaryFile: LinkedDictionaryFileReading {
    public init() {}

    public func stamp(ofPath path: String) -> LinkedDictionaryFileStamp? {
        guard let url = LocalFilePath.url(path) else { return nil }
        // シンボリックリンクはリンク先の更新を見る(リンク自体の更新時刻は，リンク先を書き換えても変わらない)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path),
              let modifiedAt = attributes[.modificationDate] as? Date, let size = attributes[.size] as? NSNumber else { return nil }
        return LinkedDictionaryFileStamp(modifiedAt: modifiedAt, size: size.intValue)
    }

    public func read(path: String) throws(LinkedDictionaryFailure) -> LinkedDictionaryContent {
        guard let url = LocalFilePath.url(path) else { throw .invalidPath }
        guard FileManager.default.fileExists(atPath: url.path) else { throw .missing }
        do {
            let file = try UserDictionaryFile.readCounting(from: url, maximumBytes: DefaultSettings.maximumLinkedDictionaryFileBytes)
            return LinkedDictionaryContent(entries: file.entries, skippedLineCount: file.skipped)
        } catch UserDictionaryFile.FileError.fileTooLarge {
            throw .tooLarge
        } catch {
            throw .unreadable
        }
    }
}
