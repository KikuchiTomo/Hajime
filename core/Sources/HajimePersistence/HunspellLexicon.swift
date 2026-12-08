#if os(Linux)
import Foundation
import Glibc
import HajimeApplication
import HajimeDomain

/// Hunspell を英単語の辞書として使う(R-02．macOS の SpellCheckerLexicon，Windows の WindowsSpellCheckerLexicon と同じ役)．
/// 調べるのは端末の中だけで，外部には送らない．
///
/// Hunspell のライブラリと英語の辞書(en_US)は distro のパッケージのものを使い，実行時に探して読み込む．
/// どちらかが無ければ，どの語も英単語とは答えず，候補も出さない(英単語の綴りの補正だけが効かなくなり，入力は続けられる)．
/// 実行時に読み込むのは，ライブラリが無い機械でもエンジンを起動できるようにするため
@MainActor
public final class HunspellLexicon: EnglishLexicon {
    /// Hunspell の共有ライブラリの名前(新しい版から順に探す)
    private static let libraryNames = ["libhunspell-1.7.so.0", "libhunspell-1.6.so.0", "libhunspell.so"]
    /// 辞書を探すフォルダ(distro ごとの置き場所)
    private static let dictionaryDirectories = ["/usr/share/hunspell", "/usr/share/myspell", "/usr/share/myspell/dicts"]

    private typealias Create = @convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>) -> OpaquePointer?
    private typealias Spell = @convention(c) (OpaquePointer, UnsafePointer<CChar>) -> Int32
    private typealias Suggest = @convention(c) (OpaquePointer, UnsafeMutablePointer<UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?>, UnsafePointer<CChar>) -> Int32
    private typealias FreeList = @convention(c) (OpaquePointer, UnsafeMutablePointer<UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?>, Int32) -> Void

    /// 読み込んだライブラリの関数と，開いた辞書
    private struct Loaded {
        let handle: OpaquePointer
        let spell: Spell
        let suggest: Suggest
        let freeList: FreeList
    }

    private let loaded: Loaded?

    /// 辞書を開けたか
    public var isAvailable: Bool { loaded != nil }

    public init() {
        loaded = Self.load(language: DefaultSettings.englishSpellCheckLanguage)
    }

    /// language(en-US)の辞書のファイル(.aff と .dic)．見つからなければ nil
    private static func dictionaryFiles(language: String) -> (affix: String, dictionary: String)? {
        let name = language.replacingOccurrences(of: "-", with: "_")
        for directory in dictionaryDirectories {
            let affix = "\(directory)/\(name).aff"
            let dictionary = "\(directory)/\(name).dic"
            if FileManager.default.fileExists(atPath: affix), FileManager.default.fileExists(atPath: dictionary) {
                return (affix, dictionary)
            }
        }
        return nil
    }

    private static func load(language: String) -> Loaded? {
        guard let files = dictionaryFiles(language: language) else { return nil }
        guard let library = libraryNames.lazy.compactMap({ dlopen($0, RTLD_NOW | RTLD_LOCAL) }).first else { return nil }
        // 関数の形は hunspell.h の宣言のとおり．番地を，その形の関数として呼ぶ
        guard let create = dlsym(library, "Hunspell_create"), let spell = dlsym(library, "Hunspell_spell"),
              let suggest = dlsym(library, "Hunspell_suggest"), let freeList = dlsym(library, "Hunspell_free_list") else { return nil }
        guard let handle = unsafeBitCast(create, to: Create.self)(files.affix, files.dictionary) else { return nil }
        return Loaded(handle: handle, spell: unsafeBitCast(spell, to: Spell.self), suggest: unsafeBitCast(suggest, to: Suggest.self),
                      freeList: unsafeBitCast(freeList, to: FreeList.self))
    }

    /// 英単語として調べる文字列か．英字とアポストロフィだけの，長すぎない語(辞書の文字コードによらず同じバイトになる)
    private static func isCheckable(_ text: String) -> Bool {
        !text.isEmpty && text.utf8.count <= DefaultSettings.maximumCorrectionLength + DefaultSettings.maximumCorrectionDistance
            && text.unicodeScalars.allSatisfy { ($0.isASCII && $0.properties.isAlphabetic) || $0 == "'" }
    }

    public func isWord(_ text: String) -> Bool {
        guard let loaded, Self.isCheckable(text) else { return false }
        return loaded.spell(loaded.handle, text) != 0
    }

    public func suggestions(for text: String) -> [String] {
        guard let loaded, Self.isCheckable(text) else { return [] }
        var list: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
        let count = loaded.suggest(loaded.handle, &list, text)
        guard count > 0, let entries = list else { return [] }
        defer { loaded.freeList(loaded.handle, &list, count) }
        return (0..<Int(count)).prefix(DefaultSettings.maximumSpellingSuggestions).compactMap { index in
            entries[index].flatMap { String(validatingCString: $0) }
        }
    }
}
#endif
