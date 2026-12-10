import Foundation
import HajimeDomain

/// 文字 n-gram の言語モデルの表(CharacterNGramModel)のファイル．
///
/// 外から取得するファイルなので，読む前に大きさを確かめ，形が合わなければ使わない．中身はログに出さない
public enum LanguageModelFile {
    public enum LoadError: Error, Equatable {
        case notFound
        case tooLarge
        case invalid
    }

    public static func load(at url: URL) throws(LoadError) -> CharacterNGramModel {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int else { throw .notFound }
        guard size <= DefaultSettings.maximumLanguageModelFileBytes else { throw .tooLarge }
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), let model = try? CharacterNGramModel(data: data) else { throw .invalid }
        return model
    }
}
