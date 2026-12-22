import Foundation
import HajimeDomain
import Testing

@Suite("日本語の文の中の英単語の回数")
struct EnglishWordFrequenciesTests {
    private func frequencies(_ text: String) -> EnglishWordFrequencies? { EnglishWordFrequencies(bytes: Array(text.utf8)) }

    @Test("R-02: 語の回数を，物差しの名詞の回数で割った値の対数を返す．大文字と小文字は区別しない")
    func ratios() throws {
        let data = try #require(frequencies("# 注記\n=noun\t100\n=unseen3\t1.5\n=unseen5\t0.5\nact\t2\ngit\t50\ngithub\t200\nzoom\t10"))
        #expect(data.logRatio(of: "git") == log(0.5))
        #expect(data.logRatio(of: "Git") == log(0.5))
        #expect(data.logRatio(of: "github") == log(2.0))
        #expect(data.logRatio(of: "act") == log(0.02))
        #expect(data.logRatio(of: "zoom") == log(0.1))
    }

    @Test("R-02: 1 回も出なかった語は，長さごとの見積もりにする．見積もりの無い長さは，いちばん近い長さの値にする")
    func unseen() throws {
        let data = try #require(frequencies("=noun\t100\n=unseen3\t1.5\n=unseen5\t0.5\ngit\t50\n"))
        #expect(data.logRatio(of: "gif") == log(0.015))
        #expect(data.logRatio(of: "tides") == log(0.005))
        #expect(data.logRatio(of: "gi") == log(0.015))
        #expect(data.logRatio(of: "international") == log(0.005))
    }

    @Test("R-02: 同じ綴りの日本語の書き方のほうが多い語を見分ける(川崎 と kawasaki)．英字で 1 回も出ない語の割合は，長さごとの見積もりにする")
    func oftenerJapanese() throws {
        let data = try #require(frequencies("=noun\t100\n=unseen6\t0.5\nkawasaki\t5\t200\nradio\t50\nzenzai\t0\t30\n"))
        #expect(data.isOftenerJapanese("kawasaki"))
        #expect(data.isOftenerJapanese("Kawasaki"))
        #expect(data.isOftenerJapanese("zenzai"))
        #expect(!data.isOftenerJapanese("radio"))
        #expect(!data.isOftenerJapanese("git"))
        #expect(data.logRatio(of: "kawasaki") == log(0.05))
        #expect(data.logRatio(of: "zenzai") == log(0.005))
    }

    @Test("R-02: 動作の名詞の回数があれば，名詞との比の対数を返す．無ければ 0")
    func actionNoun() throws {
        #expect(try #require(frequencies("=noun\t100\n=action\t50\n=unseen3\t1.5\ngit\t50\n")).actionNounLogRatio == log(2.0))
        #expect(try #require(frequencies("=noun\t100\n=unseen3\t1.5\ngit\t50\n")).actionNounLogRatio == 0)
    }

    @Test("R-02: 読みが日本語の書き方としてありえない語(file → ふぃぇ)を見分ける．語の回数の行とは混ざらない")
    func impossibleReadings() throws {
        let data = try #require(frequencies("=noun\t100\n=unseen4\t0.5\n=impossible\tfile hello\n=impossible\tsave\nfile\t50\nmate\t5\n"))
        #expect(["file", "File", "hello", "save"].allSatisfy(data.hasImpossibleReading))
        #expect(!data.hasImpossibleReading("mate"))
        #expect(data.logRatio(of: "file") == log(0.5))
        #expect(data.logRatio(of: "hello") == log(0.005))
    }

    @Test("R-02: 物差しの名詞の回数・語・見積もりのどれかが無いデータは読まない")
    func invalid() {
        #expect(frequencies("") == nil)
        #expect(frequencies("git\t50\n=unseen3\t1.5\n") == nil)
        #expect(frequencies("=noun\t100\n=unseen3\t1.5\n") == nil)
        #expect(frequencies("=noun\t100\ngit\t50\n") == nil)
    }
}
