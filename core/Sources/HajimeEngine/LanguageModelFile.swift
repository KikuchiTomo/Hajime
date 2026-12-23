import Foundation
import HajimeDomain

/// 文字 n-gram の言語モデル(CharacterNGramModel)のファイル．
///
/// 外から取得するファイルなので，読む前に大きさを確かめ，形が合わなければ使わない．中身はログに出さない．
/// アプリに同梱する言語モデルは，SHA-256 がリポジトリに書いた値と一致したものだけを使う(verified)．
/// 同梱する言語モデルは KikuchiTomo/hajime-dictionary の Releases(language-model-v0.1.0)にある．日本語版 Wikipedia と Tatoeba の文の統計から作ったデータで，
/// ライセンスは CC BY-SA 4.0(THIRD_PARTY_NOTICES.md)．版を変えるときは tools/models/fetch_zenzai.sh・tools/windows/fetch_zenzai.ps1 の値と，
/// ファイル名を書いた場所(tools/linux/stage.sh・tools/windows/stage.ps1・tools/macos/copy_language_model.sh・apps/macos/project.yml)を一緒に変える
public enum LanguageModelFile {
    public enum LoadError: Error, Equatable {
        case notFound
        case tooLarge
        case invalid
        /// 同梱の言語モデルの大きさかハッシュが，リポジトリに書いた値と合わない
        case unverified(ZenzaiModel.VerificationError)
    }

    /// インストール先(macOS はアプリの Resources)で，同梱の言語モデルを置くディレクトリの名前
    public static let directoryName = "LanguageModel"
    public static let fileName = "hajime-language-model-0.1.0.bin"
    public static let expectedSHA256 = "4e0aca9402bd88ca9b0df4e1c4bbeaa72197327eb8018f68ac04a1ca9e0e9874"
    public static let expectedSize = 73_086_564

    /// 確かめる値を持たないデータを読む(hajime-playground --ngram で，試しに作ったデータを使うため)．アプリは verified を使う
    public static func load(at url: URL) throws(LoadError) -> CharacterNGramModel {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int else { throw .notFound }
        guard size <= DefaultSettings.maximumLanguageModelFileBytes else { throw .tooLarge }
        return try read(url, checksOrder: true)
    }

    /// 同梱の言語モデルを確かめてから読む．大きさとハッシュのどちらかが違えば使わない
    public static func verified(at url: URL) throws(LoadError) -> CharacterNGramModel {
        try verified(at: url, expectedSize: expectedSize, expectedSHA256: expectedSHA256, previous: nil).model
    }

    /// 前回の記録(ADR 0017)と同じファイルなら，ハッシュを求めずに読む(StartupResources)
    static func verified(at url: URL, previous: VerificationRecord.Entry?) throws(LoadError) -> (model: CharacterNGramModel, record: VerificationRecord.Entry?) {
        try verified(at: url, expectedSize: expectedSize, expectedSHA256: expectedSHA256, previous: previous)
    }

    /// 確かめる値を渡せる形．テストで小さなファイルを使って確かめるため
    static func verified(at url: URL, expectedSize: Int, expectedSHA256: String, previous: VerificationRecord.Entry?)
        throws(LoadError) -> (model: CharacterNGramModel, record: VerificationRecord.Entry?) {
        let record: VerificationRecord.Entry?
        do {
            record = try ZenzaiModel.check(url, expectedSize: expectedSize, expectedSHA256: expectedSHA256, previous: previous)
        } catch {
            throw .unverified(error)
        }
        // ハッシュが合ったので，中身は作ったときのまま
        return (try read(url, checksOrder: false), record)
    }

    /// データをメモリーに写し取らず，ファイルのまま引く指定．データは大きく，使うのは一部なので，写すと使うメモリーがファイルの大きさだけ増える．
    /// Linux と Windows の Foundation は mappedIfSafe でも中身を全部読み込むので，必ずファイルのまま引く指定にする．
    /// 更新はデータを別のファイルに置き換えるので，開いているファイルの中身は変わらない．Windows では，引いているあいだは
    /// 名前を変えられるが消せない．インストーラーはエンジンを止めてから置き換え，ほかの利用者のエンジンが残っていても，
    /// 古いデータの名前を変えて新しいデータを置き，古いデータは次の再起動で消す(動いている実行ファイルと同じ)
    static var readingOptions: Data.ReadingOptions {
        #if os(Linux) || os(Windows)
        .alwaysMapped
        #else
        .mappedIfSafe
        #endif
    }

    private static func read(_ url: URL, checksOrder: Bool) throws(LoadError) -> CharacterNGramModel {
        guard let data = try? Data(contentsOf: url, options: readingOptions),
              let model = try? CharacterNGramModel(data: data, checksOrder: checksOrder) else { throw .invalid }
        return model
    }
}
