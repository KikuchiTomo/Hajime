import Foundation
import HajimeDomain
import KanaKanjiConverterModule

/// 確定した語句を，いつ学ばせるかを決める．メモリの中だけに持ち，ファイルには書かない(学習のファイルの形は変えない)．
///
/// - 確定した語句は，次の入力が始まるまで待つ(wait)．すぐに消したら捨てる(discard)
/// - 打ち間違いらしい語句は，1 回目の確定では学ばせずに覚えておき，2 回目の確定で学ばせる(settle)
struct PhraseLearning {
    private struct Held: Equatable {
        var word: String
        var ruby: String
    }

    /// 語句を学ばせるかの見立て
    enum Judgement {
        /// 打ち間違いらしい所がある．1 回目の確定では学ばせない
        case doubtful
        /// 学ばせてよいが，学んだあとに語句だけを見ると打ち間違いと見分けられない(辞書の語を含む，選び直した)．
        /// 1 回だけ学んだ怪しい語句は予測に出さないので(wasLearnedOnce)，2 回分を学ばせて，それらと分ける
        case confirmed
        case plain
    }

    private var waiting: (phrase: KanaKanjiConverterModule.Candidate, judgement: Judgement)?
    /// 1 回目の確定で学ばせなかった語句．古い順
    private var held: [Held] = []

    mutating func wait(for phrase: KanaKanjiConverterModule.Candidate, judgement: Judgement) {
        waiting = (phrase, judgement)
    }

    mutating func discard() -> KanaKanjiConverterModule.Candidate? {
        defer { waiting = nil }
        return waiting?.phrase
    }

    /// 待っている語句を取り出し，学ばせる回数を返す．2 回目に確定した語句は，1 回目の分も数えて 2 回学ばせる
    mutating func settle() -> (phrase: KanaKanjiConverterModule.Candidate?, times: Int) {
        guard let (phrase, judgement) = waiting, let element = phrase.data.first else { return (nil, 0) }
        waiting = nil
        let item = Held(word: element.word, ruby: element.ruby)
        if let index = held.firstIndex(of: item) {
            held.remove(at: index)
            return (phrase, 2)
        }
        switch judgement {
        case .plain: return (phrase, 1)
        case .confirmed: return (phrase, 2)
        case .doubtful: break
        }
        held.append(item)
        if held.count > DefaultSettings.maximumHeldPhrases { held.removeFirst(held.count - DefaultSettings.maximumHeldPhrases) }
        return (phrase, 0)
    }

    /// 学習から引いた語が，1 回だけ確定したものか．変換器は回数を返さないので，回数と読みの長さで決まる語の値から見分ける
    /// (fork の LongTermLearningMemory.valueForData と同じ式)
    static func wasLearnedOnce(_ element: DicdataElement) -> Bool {
        func value(count: Double) -> Double { -1 - 4 / Double(element.ruby.count) - 3 * pow(1 - count / 255, 3) }
        return Double(element.value()) < value(count: 1.5)
    }
}
