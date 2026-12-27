import Foundation
import HajimeDomain

/// 外から取得するモデルとデータのファイル(nihongoKit・探索のデータ・言語モデル)を確かめられなかった理由
public enum ModelFileError: Error, Equatable, Sendable {
    case fileNotFound
    case sizeMismatch(actual: Int)
    case hashMismatch
}

/// 外から取得するファイルの大きさとハッシュを確かめる(NihongoKitModel・LanguageModelFile・SearchTables で共有)．
///
/// SHA-256 がリポジトリに書いた値と一致したものだけを使う(docs/dev/SECURITY-MODEL.md)
enum ModelFileCheck {
    /// 合えば，このファイルの記録を返す(属性を読めなければ nil)．
    /// 大きさ・更新日時・ファイル ID と照らし合わせる値と場所が前回の記録 previous と同じなら，読まずに合ったものとする(ADR 0017)．
    /// 属性は読む前に得る．読んでいるあいだに書き換えられたら更新日時が変わるので，次の起動で確かめ直す
    static func check(_ url: URL, expectedSize: Int, expectedSHA256: String, previous: VerificationRecord.Entry?)
        throws(ModelFileError) -> VerificationRecord.Entry? {
        let record = FileDigest.stamp(at: url).flatMap { stamp in
            stamp.size == Int64(expectedSize)
                ? VerificationRecord.Entry(location: url.path, expectedSHA256: expectedSHA256,
                                           files: FileStamp.digest(of: [(name: url.lastPathComponent, stamp: stamp)]))
                : nil
        }
        if let record, record == previous { return record }
        guard let (handle, size) = FileDigest.openRegularFile(at: url) else { throw .fileNotFound }
        guard size == expectedSize else { throw .sizeMismatch(actual: size) }
        guard try sha256(of: handle, maximumBytes: expectedSize) == expectedSHA256 else { throw .hashMismatch }
        return record
    }

    /// 決まった大きさを超えたら読むのをやめる(FileDigest.sha256)．超えたときは読んだ量を大きさとして返す
    static func sha256(of handle: FileHandle, maximumBytes: Int) throws(ModelFileError) -> String {
        do {
            return try FileDigest.sha256(of: handle, maximumBytes: maximumBytes)
        } catch {
            throw .sizeMismatch(actual: error.readBytes)
        }
    }
}

/// 自前のモデル nihongoKit(Hajime IME のために一から学習した，文字ごとのかな漢字変換のモデル．CC BY-SA 4.0)のファイル．
/// 自作の推論エンジン(HajimeInference)で動かし，仲裁役(NihongoKitScorer)と打ち間違いの訂正(NihongoKitTypoService)に使う．
///
/// 外から取得するファイルなので，SHA-256 がリポジトリに書いた値と一致したものだけを使う(docs/dev/SECURITY-MODEL.md)
public struct NihongoKitModel: Sendable, Equatable {
    /// 置く場所の名前
    public static let directoryName = "NihongoKit"
    /// 取得元とハッシュを変えるときは，tools/models/fetch_models.sh・tools/windows/fetch_models.ps1・tools/macos/copy_nihongokit_model.sh・
    /// apps/macos/project.yml・tools/linux/stage.sh・tools/windows/stage.ps1 のファイル名と一緒に変える
    public static let fileName = "nihongoKit-matsu-mv6e-Q4_K_M.gguf"
    public static let expectedSHA256 = "05574a37e6bba7a2723d01c360234384b018d7d77d81a2ad480220598077773d"
    public static let expectedSize = 19_719_264

    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// ファイルを確かめてから作る．大きさとハッシュのどちらかが違えば使わない
    public static func verified(at url: URL) throws(ModelFileError) -> NihongoKitModel {
        try verified(at: url, expectedSize: expectedSize, expectedSHA256: expectedSHA256)
    }

    /// 学習中の重みを評価するために，リポジトリに書いていないファイルを読む(hajime-playground --nihongokit-sha256)．
    /// 確かめずには読まない．呼ぶ側が渡した SHA-256 と一致したものだけを使う(大きさは今のファイルの大きさ)．アプリは verified(at:) だけを使う
    public static func verified(at url: URL, experimentalSHA256: String) throws(ModelFileError) -> NihongoKitModel {
        guard let stamp = FileDigest.stamp(at: url) else { throw .fileNotFound }
        return try verified(at: url, expectedSize: Int(stamp.size), expectedSHA256: experimentalSHA256.lowercased())
    }

    /// 確かめる値を渡せる形．テストで小さなファイルを使って確かめるため
    static func verified(at url: URL, expectedSize: Int, expectedSHA256: String) throws(ModelFileError) -> NihongoKitModel {
        _ = try ModelFileCheck.check(url, expectedSize: expectedSize, expectedSHA256: expectedSHA256, previous: nil)
        return NihongoKitModel(url: url)
    }

    /// 前回の記録(ADR 0017)と同じファイルなら，ハッシュを求めずに使う(StartupResources)
    static func verified(at url: URL, previous: VerificationRecord.Entry?) throws(ModelFileError) -> (model: NihongoKitModel, record: VerificationRecord.Entry?) {
        let record = try ModelFileCheck.check(url, expectedSize: expectedSize, expectedSHA256: expectedSHA256, previous: previous)
        return (NihongoKitModel(url: url), record)
    }
}
