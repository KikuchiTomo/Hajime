// azooKey の fork を組み込むときだけ(Package.swift の trait AzooKey)
#if AzooKey
import Foundation
import KanaKanjiConverterModuleWithDefaultDictionary

/// 同梱の辞書の本文(louds/・cb/・p/ の約 2 万のファイル)を 1 つのファイルにまとめる(DictionaryPack)．
/// アプリは使わず，辞書を配る前に hajime-playground --pack-dictionary が 1 度だけ使う(tools/dictionary/pack.sh)
public enum DictionaryPackFile {
    public static var name: String { DictionaryPackBuilder.fileName }

    /// directory の辞書をまとめて file に書く．書く前に，元の辞書のすべてのノードの語と一致することを確かめる
    public static func write(dictionaryDirectory directory: URL, to file: URL) throws -> (nodes: Int, words: Int, bytes: Int) {
        let data = try DictionaryPackBuilder.build(directory: directory)
        let checked = try DictionaryPackBuilder.verify(data, matches: directory)
        try data.write(to: file, options: .atomic)
        return (checked.nodes, checked.words, data.count)
    }
}
#endif
