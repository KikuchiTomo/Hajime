import Foundation
import HajimeDomain

/// 変換の候補の書き方を，読みと前後と方針で直す(今のエンジンの後処理と同じ決まり．どのエンジンの候補にも当てる)．
/// 候補は語の並び(表記・読み・左の品詞・利用者が選んだ語か)で渡す．学習した語とユーザー辞書の語は，利用者が選んだ書き方なので変えない
public final class CandidateWriting: @unchecked Sendable {
    // @unchecked Sendable: 覚えは NSLock で守る．裏の変換と表の変換が同じ覚えを使う
    /// 候補の語
    public struct Word: Sendable {
        public var text: String
        /// 読み(カタカナ．辞書の読みと同じ形)
        public var ruby: String
        public var leftClass: Int
        /// 学習した語かユーザー辞書の語
        public var isChosen: Bool

        public init(text: String, ruby: String, leftClass: Int, isChosen: Bool) {
            self.text = text
            self.ruby = ruby
            self.leftClass = leftClass
            self.isChosen = isChosen
        }
    }

    private struct Key: Hashable {
        let word: String
        let ruby: String
        let lcid: Int
    }

    /// 結果が「書き直さない」のときも覚える
    private enum Rewrite {
        case unchanged
        case changed(String)
    }

    /// 使い方で変わる語の規則の覚え
    public let usage: UsageWritingMemo
    private let contentClasses: [ClosedRange<Int>]
    private let limit: Int
    private let lock = NSLock()
    private var words: [Key: Rewrite] = [:]
    private var readings: [String: String] = [:]

    /// - Parameters:
    ///   - contentClasses: 助詞・助動詞・記号でない語の左の品詞(方針で漢字にする語を選ぶ)
    ///   - limit: 覚える数の上限．越えたら捨てて覚え直す(使うメモリを抑える)
    public init(contentClasses: [ClosedRange<Int>], limit: Int) {
        self.contentClasses = contentClasses
        self.limit = limit
        usage = UsageWritingMemo(limit: limit)
    }

    /// 読み(カタカナ)のひらがな
    public func hiragana(_ ruby: String) -> String {
        if let found = lock.withLock({ readings[ruby] }) { return found }
        let converted = KanaWidth.hiragana(from: ruby)
        lock.withLock {
            if readings.count >= limit { readings.removeAll(keepingCapacity: true) }
            readings[ruby] = converted
        }
        return converted
    }

    /// 語の終わりのかなが読みに無い候補(めずらしから → 珍し辛い: 辛い の読みは から で，い は読みに無い)と，
    /// 1 つの数の途中で書き方が変わる候補(100-000一)でないか
    public func fitsReading(_ words: [Word]) -> Bool {
        words.allSatisfy(Self.endsAsRead) && TypedDigits.writesConsistently(words.map { ($0.text, $0.ruby) })
    }

    /// 語の終わりのかなが，語の読みの終わりと同じか
    private static func endsAsRead(_ word: Word) -> Bool {
        // 利用者が入れた語(ユーザー辞書・取り込んだ辞書)と学習した語は，読みに無いかなで終わってもよい(「電圧ピヨ」)
        guard !word.isChosen else { return true }
        let tail = word.text.reversed().prefix { ("ぁ" ... "ゖ").contains($0) || ("ァ" ... "ヶ").contains($0) }
        guard !tail.isEmpty, tail.count < word.text.count else { return true }
        // づ と ず，ぢ と じ は辞書の読みでは同じに書く(見づらい の読みは みずらい)
        func plain(_ text: String) -> String { KanaWidth.hiragana(from: text).replacingOccurrences(of: "づ", with: "ず").replacingOccurrences(of: "ぢ", with: "じ") }
        return plain(word.ruby).hasSuffix(plain(String(tail.reversed())))
    }

    /// 語の書き方だけを直した語の並び(読みまで見て決まる書き方・方針の漢字・使い方で変わる語)．読みと語の区切りは変えない．変わらなければ nil
    /// - Parameter startsSentence: 最初の語が文の頭か
    public func rewritten(_ words: [Word], startsSentence: Bool) -> [String]? {
        var result = words.map(\.text)
        var changed = false
        for (index, word) in words.enumerated() where !word.isChosen {
            guard let text = rewrittenWord(word) else { continue }
            result[index] = text
            changed = true
        }
        let usage = UsageWriting.rewritten(
            words: words.indices.map { (word: result[$0], reading: hiragana(words[$0].ruby)) },
            skip: Set(words.indices.filter { words[$0].isChosen }), startsSentence: startsSentence, memo: usage)
        for (index, text) in usage.enumerated() {
            guard let text else { continue }
            result[index] = text
            changed = true
        }
        return changed ? result : nil
    }

    private func rewrittenWord(_ word: Word) -> String? {
        let key = Key(word: word.text, ruby: word.ruby, lcid: word.leftClass)
        if let found = lock.withLock({ words[key] }) {
            if case .changed(let text) = found { return text }
            return nil
        }
        let reading = hiragana(word.ruby)
        let result = TypedDigits.restored(word: word.text, reading: reading) ?? ReadingNotation.rewritten(word: word.text, reading: reading)
            ?? kanjiPreferred(word.text, reading: reading, leftClass: word.leftClass)
        lock.withLock {
            if words.count >= limit { words.removeAll(keepingCapacity: true) }
            words[key] = result.map(Rewrite.changed) ?? .unchanged
        }
        return result
    }

    /// かなで書かれた語(きれい)が，方針で漢字にする語(綺麗)なら漢字の書き方．
    /// 読みが 2 字以下の語(ます，しろ)，助詞・助動詞・記号，読みから漢字が 1 つに決まらない語は替えない
    private func kanjiPreferred(_ word: String, reading: String, leftClass: Int) -> String? {
        guard reading.count >= 3, word == reading, EmojiRelevance.isHiragana(word), contentClasses.contains(where: { $0.contains(leftClass) }) else { return nil }
        return KanjiPreferredWords.written(forReading: reading)
    }

    /// 前後の文字で書き方を直した語の並び(ContextWriting)．語の区切りは変えず，語 1 つ全体を直す箇所だけを使う．変わらなければ nil
    public static func contextRewritten(_ words: [Word]) -> [String]? {
        // 直すのは語 1 つ全体なので，一覧に載る語が無ければ文を調べない
        guard words.contains(where: { ContextWriting.hasRule(for: $0.text) }) else { return nil }
        let matches = ContextWriting.matches(in: words.map(\.text).joined())
        guard !matches.isEmpty else { return nil }
        var starts: [Int] = []
        var offset = 0
        for word in words {
            starts.append(offset)
            offset += word.text.count
        }
        var result = words.map(\.text)
        var changed = false
        for match in matches {
            guard let index = starts.firstIndex(of: match.range.lowerBound), index < words.count,
                  starts[index] + words[index].text.count == match.range.upperBound, !words[index].isChosen else { continue }
            result[index] = match.replacement
            changed = true
        }
        return changed ? result : nil
    }
}

extension LatticeConverter.Path {
    /// 書き方を直すための語の並び(読みはカタカナ．自作のエンジンの経路には，まだ学習とユーザー辞書の語が無い)
    public func writingWords(reading: String) -> [CandidateWriting.Word] {
        let scalars = Array(reading.unicodeScalars)
        return words.map { word in
            let part = scalars[word.range.clamped(to: scalars.indices)].map { scalar in
                (0x3041...0x3096).contains(scalar.value) || scalar.value == 0x309D || scalar.value == 0x309E
                    ? Unicode.Scalar(scalar.value + 0x60) ?? scalar : scalar
            }
            return .init(text: word.surface, ruby: String(String.UnicodeScalarView(part)), leftClass: word.leftClass, isChosen: false)
        }
    }
}

extension CandidateWriting {
    /// 一覧の候補の語を，書き方を直すための語の並びにする
    public static func words(of candidate: ConvertedCandidate) -> [Word] {
        candidate.words.map { Word(text: $0.surface, ruby: $0.ruby, leftClass: $0.leftClass, isChosen: $0.isLearned || $0.isFromUserDictionary) }
    }

    /// 今のエンジンと同じく，読みに合わない候補を外し，読み・方針・使い方で書き方を直した候補を元の候補のすぐ前に足す．
    /// 文全体の候補には，前後の文字で書き方を直した候補も足す(contextWriting)
    public func writing(_ candidates: [ConvertedCandidate], startsSentence: Bool, contextWriting: Bool) -> [ConvertedCandidate] {
        func replaced(_ candidate: ConvertedCandidate, with texts: [String]) -> ConvertedCandidate {
            var result = candidate
            for index in result.words.indices { result.words[index].surface = texts[index] }
            result.text = texts.joined()
            return result
        }
        let fitting = candidates.filter { fitsReading(Self.words(of: $0)) }
        let notated = fitting.flatMap { candidate -> [ConvertedCandidate] in
            // 語をつないだ文字と候補の文字が違う候補(記号・日付など)は変えない
            guard candidate.text == candidate.words.map({ $0.surface }).joined(),
                  let texts = self.rewritten(Self.words(of: candidate), startsSentence: startsSentence) else { return [candidate] }
            return [replaced(candidate, with: texts), candidate]
        }
        guard contextWriting else { return notated }
        return notated.flatMap { candidate -> [ConvertedCandidate] in
            guard candidate.text == candidate.words.map({ $0.surface }).joined(), let texts = Self.contextRewritten(Self.words(of: candidate)) else { return [candidate] }
            return [replaced(candidate, with: texts), candidate]
        }
    }
}
