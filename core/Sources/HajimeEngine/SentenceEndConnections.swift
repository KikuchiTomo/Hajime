import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary

/// 最後の語の品詞から，文末(品詞の番号 CIDData.EOS)へのつながりの値を引くもの．
///
/// 変換器は，最後の語と文末のつながりの値を足さない(FullInputProcessing.updateResultNode)．辞書には値があるので，ここで引く．
/// 辞書のファイルは直に読まず，変換器の読み方で引く(本文を 1 つのファイルにまとめた辞書でも，まとめる前の辞書でも同じ値になる)．
/// 変換のスレッドと分けるため，変換器とは別に持つ(使った品詞の行だけを読む)
final class SentenceEndConnections: @unchecked Sendable {
    private let lock = NSLock()
    private let store: DicdataStore

    init(dictionaryDirectory: URL) {
        store = DicdataStore(dictionaryURL: dictionaryDirectory)
    }

    func value(after partOfSpeech: Int, end: Int) -> Float {
        lock.withLock { Float(store.getCCValue(partOfSpeech, end)) }
    }
}
