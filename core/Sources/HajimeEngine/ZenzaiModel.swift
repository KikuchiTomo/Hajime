import Foundation
import HajimeDomain

/// Zenzai(文脈を見るニューラルかな漢字変換)のモデルのファイル．
///
/// 外から取得するファイルなので，SHA-256 がリポジトリに書いた値と一致したものだけを使う(docs/dev/SECURITY-MODEL.md)．
/// 値を変えるときは docs/dev/adr/0006-zenzai.md の手順で，取得元とバージョンを確かめてから書き換える．
public struct ZenzaiModel: Sendable, Equatable {
    public enum VerificationError: Error, Equatable {
        case fileNotFound
        case sizeMismatch(actual: Int)
        case hashMismatch
    }

    /// 使えるモデルの種類．どれも zenz の v3 の形式で，同じ使い方で読める
    public enum Variant: String, Sendable, Equatable, CaseIterable {
        /// Miwa-Keita/zenz-v3.2-small-gguf(Apache-2.0．今のモデルカードは CC BY-SA 4.0)の ggml-model-Q5_K_M.gguf．Hugging Face のコミット c67e03e07d215c869f591b274c1631170d3e11fe
        case small
        /// Miwa-Keita/zenz-v3.2-xsmall-gguf(Apache-2.0．今のモデルカードは CC BY-SA 4.0)の ggml-model-Q5_K_M.gguf．Hugging Face のコミット 4f5423f0fad41a73b1242eb96fe5c12ae4fdca83．
        /// small より小さく速いが，変換の精度は下がる
        case xsmall

        public var fileName: String {
            switch self {
            case .small: "zenz-v3.2-small-Q5_K_M.gguf"
            case .xsmall: "zenz-v3.2-xsmall-Q5_K_M.gguf"
            }
        }

        public var expectedSHA256: String {
            switch self {
            case .small: "29c223d4c23327b80fd13ebb5ab2555057a46317997d5da391584ffbef0db673"
            case .xsmall: "00c64b3d318045a708d0cad5434faccab10f5481a49e6362864551fd0995fa58"
            }
        }

        public var expectedSize: Int {
            switch self {
            case .small: 73_871_936
            case .xsmall: 20_970_304
            }
        }
    }

    /// 自前のモデル nihongoKit(Hajime IME のために一から学習した，文字ごとのかな漢字変換のモデル．CC BY-SA 4.0)のファイル．
    /// Zenzai と同じ形のプロンプトで読めるので，仲裁役(CandidateArbiter)の採点に，Zenzai と同じ検証木の採点でこのファイルを使う
    public enum NihongoKit {
        /// 置く場所の名前(インストール先の Zenzai・Jinen と並べる)
        public static let directoryName = "NihongoKit"
        /// 取得元とハッシュを変えるときは，tools/models/fetch_zenzai.sh・tools/windows/fetch_zenzai.ps1・tools/macos/copy_nihongokit_model.sh・
        /// apps/macos/project.yml・tools/linux/stage.sh・tools/windows/stage.ps1 のファイル名と一緒に変える
        public static let fileName = "nihongoKit-matsu-ema48000-Q4_K_M.gguf"
        public static let expectedSHA256 = "7ab14ebbaa3bb5fbfc960d03890e2d66cab80a66ca76471d1ab11ba12e6a276f"
        public static let expectedSize = 19_719_264

        /// ファイルを確かめてから作る．大きさとハッシュのどちらかが違えば使わない
        public static func verified(at url: URL) throws(VerificationError) -> ZenzaiModel {
            try ZenzaiModel.verified(at: url, expectedSize: expectedSize, expectedSHA256: expectedSHA256)
        }

        /// 前回の記録(ADR 0017)と同じファイルなら，ハッシュを求めずに使う(StartupResources)
        static func verified(at url: URL, previous: VerificationRecord.Entry?) throws(VerificationError) -> (model: ZenzaiModel, record: VerificationRecord.Entry?) {
            let record = try check(url, expectedSize: expectedSize, expectedSHA256: expectedSHA256, previous: previous)
            return (ZenzaiModel(url: url), record)
        }
    }

    public static let expectedSHA256 = Variant.small.expectedSHA256
    public static let expectedSize = Variant.small.expectedSize
    public static let fileName = Variant.small.fileName

    public let url: URL

    /// 表示の変換とは別の推論の文脈で Zenzai を使うための場所(打ち間違いの訂正 ZenzaiTypoService が使う)．
    ///
    /// azooKey は Zenzai を場所(URL の文字列)ごとに 1 つ共有し，推論を 1 本ずつ流す．訂正が表示の変換と同じ文脈を使うと，
    /// 訂正を求めているあいだ打鍵の変換が待たされる(CPU で推論する Windows では 1〜2 秒止まる)．
    /// フラグメントを付けた URL は別の文脈になる．読むファイル(path)は同じなので，モデルの重みは共有したまま
    public var separateContextURL: URL {
        URL(string: url.absoluteString + "#" + Self.separateContextFragment) ?? url
    }

    static let separateContextFragment = "typo"

    /// ファイルを確かめてから作る．大きさとハッシュのどちらかが違えば使わない
    public static func verified(at url: URL, variant: Variant = .small) throws(VerificationError) -> ZenzaiModel {
        try verified(at: url, expectedSize: variant.expectedSize, expectedSHA256: variant.expectedSHA256)
    }

    /// 追加学習したモデルを評価するために，リポジトリに書いていないファイルを読む(hajime-playground --zenzai-sha256)．
    /// 確かめずには読まない．呼ぶ側が渡した SHA-256 と一致したものだけを使う(大きさは今のファイルの大きさ)．アプリは variant を渡す形だけを使う
    public static func verified(at url: URL, experimentalSHA256: String) throws(VerificationError) -> ZenzaiModel {
        guard let stamp = FileDigest.stamp(at: url) else { throw .fileNotFound }
        return try verified(at: url, expectedSize: Int(stamp.size), expectedSHA256: experimentalSHA256.lowercased())
    }

    /// 確かめる値を渡せる形．テストで小さなファイルを使って確かめるため
    static func verified(at url: URL, expectedSize: Int, expectedSHA256: String) throws(VerificationError) -> ZenzaiModel {
        _ = try check(url, expectedSize: expectedSize, expectedSHA256: expectedSHA256, previous: nil)
        return ZenzaiModel(url: url)
    }

    /// 前回の記録(ADR 0017)と同じファイルなら，ハッシュを求めずに使う(StartupResources)
    static func verified(at url: URL, variant: Variant, previous: VerificationRecord.Entry?)
        throws(VerificationError) -> (model: ZenzaiModel, record: VerificationRecord.Entry?) {
        let record = try check(url, expectedSize: variant.expectedSize, expectedSHA256: variant.expectedSHA256, previous: previous)
        return (ZenzaiModel(url: url), record)
    }

    /// モデルのファイルの大きさとハッシュを確かめる(JinenModel と共有)．合えば，このファイルの記録を返す(属性を読めなければ nil)．
    /// 大きさ・更新日時・ファイル ID と照らし合わせる値と場所が前回の記録 previous と同じなら，読まずに合ったものとする(ADR 0017)．
    /// 属性は読む前に得る．読んでいるあいだに書き換えられたら更新日時が変わるので，次の起動で確かめ直す
    static func check(_ url: URL, expectedSize: Int, expectedSHA256: String, previous: VerificationRecord.Entry?)
        throws(VerificationError) -> VerificationRecord.Entry? {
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
    static func sha256(of handle: FileHandle, maximumBytes: Int) throws(VerificationError) -> String {
        do {
            return try FileDigest.sha256(of: handle, maximumBytes: maximumBytes)
        } catch {
            throw .sizeMismatch(actual: error.readBytes)
        }
    }
}
