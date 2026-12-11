import HajimeDomain
import Testing

@Suite("リンクした辞書")
struct LinkedDictionaryTests {
    @Test("ユーザー辞書の単語のあとに並べ，読みと単語が同じものはユーザー辞書の品詞とコメントを使う")
    func mergePrefersUser() {
        let user = [UserDictionaryEntry(reading: "はじめ", word: "Hajime IME", wordClass: .properNoun, comment: "製品名")]
        let linked = [
            UserDictionaryEntry(reading: "はじめ", word: "Hajime IME", comment: "リンク"),
            UserDictionaryEntry(reading: "はじめ", word: "初め"),
            UserDictionaryEntry(reading: "はじめ", word: "初め", wordClass: .adverb),
        ]
        let merged = LinkedDictionaryMerging.merged(user: user, linked: linked)
        #expect(merged == [user[0], linked[1]])
    }

    @Test("リンクした辞書が空なら，ユーザー辞書のまま")
    func mergeEmpty() {
        let user = [UserDictionaryEntry(reading: "あ", word: "亜"), UserDictionaryEntry(reading: "あ", word: "亜")]
        #expect(LinkedDictionaryMerging.merged(user: user, linked: []) == user)
    }

    @Test("保存した一覧から，id かパスが空のもの・重なるものを除き，上限の数までにする")
    func sanitized() {
        let many = (0..<DefaultSettings.maximumLinkedDictionaries + 2).map { LinkedDictionary(id: "id\($0)", path: "/words/\($0).tsv") }
        let list = [LinkedDictionary(id: "", path: "/a.tsv"), LinkedDictionary(id: "x", path: ""),
                    LinkedDictionary(id: "id0", path: "/other.tsv"), LinkedDictionary(id: "y", path: "/words/0.tsv")]
        let result = LinkedDictionary.sanitized([many[0]] + list + many.dropFirst())
        #expect(result == Array(many.prefix(DefaultSettings.maximumLinkedDictionaries)))
    }

    @Test("パスの長さが上限ちょうどならリンクでき，1 バイト長いパスと空のパスはリンクできない．保存した一覧からも除く")
    func pathLimit() {
        let longest = "/" + String(repeating: "あ", count: (DefaultSettings.maximumLinkedDictionaryPathBytes - 1) / 3)
        #expect(longest.utf8.count == DefaultSettings.maximumLinkedDictionaryPathBytes)
        #expect(LinkedDictionary.isLinkable(path: longest))
        #expect(!LinkedDictionary.isLinkable(path: longest + "a"))
        #expect(!LinkedDictionary.isLinkable(path: ""))
        let kept = LinkedDictionary(id: "a", path: longest)
        #expect(LinkedDictionary.sanitized([LinkedDictionary(id: "b", path: longest + "a"), kept]) == [kept])
    }

    @Test("ファイルが無いときは空にし，ファイルはあるのに読めないときは前回の内容を残す")
    func keepsPreviousEntries() {
        let kept = LinkedDictionaryFailure.allCases.filter(\.keepsPreviousEntries)
        #expect(kept == [.unreadable, .tooLarge, .tooManyEntries])
    }

    @Test("ログに出したときにパスを出さない")
    func descriptionHidesPath() {
        let dictionary = LinkedDictionary(id: "id", path: "/home/someone/words.tsv")
        #expect(!"\(dictionary)".contains("someone"))
        #expect(!String(reflecting: dictionary).contains("someone"))
    }
}
