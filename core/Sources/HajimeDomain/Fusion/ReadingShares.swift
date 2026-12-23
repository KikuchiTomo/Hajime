import Foundation

/// 語(表記)をその読みで読む割合のデータ．候補を選ぶときに，文字の並びの点が見ない「その読みで読むか」を足すのに使う．
///
/// 言語モデルの点は log P(表記)だけで，「氷の上」の氷を ひょう と読むか こおり と読むかを区別しない．そのままだと，
/// ほかの漢字と付いたときだけの読み(流氷の ひょう，海水の かい)の漢字が，1 語で使われる位置に出る．
/// - 値は log P(読み | 表記) - log(その表記でいちばんよく使う読みの P)．0 以下で，いちばんよく使う読みとデータに無い組は 0
/// - 漢字 1 字の語の割合は，1 語として立っているとき(前の体言・接頭辞に付かず，後ろに助詞・助動詞・記号が続くか，文が終わるとき)のものなので，立っている所でだけ足す
/// - データは辞書と一緒に作る(reading-shares.tsv: 読み(カタカナ)<TAB>表記<TAB>値)．後ろに体言が続くときだけの活用の形は，同じ字の体言(中 = なか)と
///   分けて引くため，表記と値の間に印(stemMark)の欄を入れる
public struct ReadingShares: Sendable {
    /// 候補の中の 1 語
    public struct Word: Sendable, Equatable {
        /// 語の品詞の種類
        public enum Kind: Sendable, Equatable {
            /// 1 語で立つ体言(一般名詞・サ変名詞・形容動詞・代名詞・副詞)
            case standing
            /// ほかの語に付く体言(接尾・接頭・助数詞)と，固有名詞・数
            case attaching
            /// 後ろに体言が続くときだけの，用言の活用の形(入る の 入，終わる の 終わ)
            case stem
            /// 助詞・助動詞・記号など，体言でないもの
            case other
        }

        public var surface: String
        /// 読み(カタカナ)
        public var ruby: String
        public var kind: Kind
        /// 次の語が前に付くことがある終わり方か(体言・用言・接頭辞で終わる語)．助詞で終わる語(「海の」)は false
        public var holdsNext: Bool
        /// 前の語に付くことがある語か(体言・接尾辞)
        public var joinsPrevious: Bool
        /// 助詞・助動詞・記号で始まる語か．これが続くとき，前の体言は 1 語で立っている
        public var startsWithFunctionWord: Bool

        public init(surface: String, ruby: String, kind: Kind, holdsNext: Bool, joinsPrevious: Bool, startsWithFunctionWord: Bool = false) {
            self.surface = surface
            self.ruby = ruby
            self.kind = kind
            self.holdsNext = holdsNext
            self.joinsPrevious = joinsPrevious
            self.startsWithFunctionWord = startsWithFunctionWord
        }
    }

    public enum FormatError: Error, Equatable {
        case invalid
    }

    private let values: [String: Float]
    /// 後ろに体言が続くときだけの活用の形の行に付ける印
    static let stemMark = "stem"
    /// 2 つの語をつなげた字と，並べた読みの行に付ける印
    static let joinedMark = "joined"
    /// 行の先頭での割合の行に付ける印
    static let startMark = "start"

    /// - Parameter text: 1 行に「読み(カタカナ)<TAB>表記<TAB>値(0 以下)」か「読み<TAB>表記<TAB>stem か joined か start<TAB>値」
    public init(text: String) throws(FormatError) {
        var values: [String: Float] = [:]
        for line in text.utf8.split(separator: UInt8(ascii: "\n")) {
            guard let tab = line.lastIndex(of: UInt8(ascii: "\t")), let key = String(line[..<tab]), key.utf8.contains(UInt8(ascii: "\t")),
                  let number = String(line[line.index(after: tab)...]), let value = Float(number), value <= 0 else { throw .invalid }
            values[key] = value
        }
        self.values = values
    }

    /// 候補の語の並びの点の合計(0 以下)
    /// - Parameter includesStanding: 1 語で立つ体言の語の点も足すか．その語の辞書の値に割合がもう入っている変換の値に足すときは false
    /// - Parameter preceding: 最初の語の前の文字(入力位置の前の文字)．体言で終わっていれば，最初の語はそれに付くことがある(「富士」のあとの さん)．
    ///   空なら，前に何も無いと分かっている(欄の先頭)．nil なら，前が分からない(アプリが教えない)
    public func score(of words: [Word], includesStanding: Bool, preceding: String?) -> Double {
        let continuesWord = preceding?.unicodeScalars.last.map(Self.endsWord) ?? false
        var total = 0.0
        for (index, word) in words.enumerated() {
            total += Double(joinedShare(in: words, at: index))
            if word.kind == .stem {
                // 後ろが記号か，文の終わりのときだけ足す．ひらがなが続くときは，送りがなのある用言(下|した，帰|れた)が割れたもの，
                // ほかの語が続くときは，つながった 1 語(蹴|散らす)かもしれない
                if index + 1 < words.count {
                    guard words[index + 1].startsWithFunctionWord, !Self.startsWithHiragana(words[index + 1].surface) else { continue }
                }
                total += Double(values[word.ruby + "\t" + word.surface + "\t" + Self.stemMark] ?? 0)
                continue
            }
            guard word.kind == .attaching || (word.kind == .standing && includesStanding) else { continue }
            guard let (value, isSingle, endsInKana) = share(of: word) else { continue }
            if isSingle {
                let attachesBefore = index > 0 ? words[index - 1].holdsNext : continuesWord
                // 後ろが助詞・助動詞・記号か，文の終わりのときだけ，1 語で立っているとみる．ほかの語が続くときは，熟語(月|見)か，
                // 送りがなのある 1 語が割れたもの(少し を 少|しね と切ったもの)かもしれない
                let attachesAfter = !endsInKana && index + 1 < words.count && !words[index + 1].startsWithFunctionWord
                guard !attachesBefore, !attachesAfter else { continue }
                if index == 0, preceding == nil {
                    // 前が分からないとき，付く語の品詞の語(等，来，車)は，前の体言の続きとみて足さない
                    guard word.kind == .standing else { continue }
                    total += Self.mixed(Double(value), attached: DefaultSettings.attachedStartShare)
                    continue
                }
                if index == 0, preceding?.isEmpty == true {
                    // 欄の先頭でも，語の途中から打つことがある(表のセル，書き直し)．行の先頭でその読みになる割合が分かっていれば，それを使う(症により)．
                    // 分からなければ，行の先頭が付く語である割合より下には下げない
                    // 割合は，後ろに助詞などが続く行で数えたものなので，その 1 字だけの入力(だい，でん)には使わない
                    let atStart = endsInKana || words.count == 1 ? nil : values[word.ruby + "\t" + word.surface + "\t" + Self.startMark].map(Double.init)
                    total += max(atStart ?? -.infinity, Self.mixed(Double(value), attached: DefaultSettings.attachedLineStartShare))
                    continue
                }
            } else if word.kind == .attaching {
                continue
            }
            total += Double(value)
        }
        return total
    }

    /// 漢字 1 字の語が 2 つ並び，つなげた字が知られた 1 語で，並べた読みがその語の読みに無いときの点(雨|音 = あめ|ね．雨音 は あまおと)．
    /// index が並びの 1 つ目の語でなければ 0．前後にも漢字が続くときは，どこまでが 1 語か分からないので足さない
    private func joinedShare(in words: [Word], at index: Int) -> Float {
        guard index + 1 < words.count else { return 0 }
        let first = words[index], second = words[index + 1]
        guard Self.isSingleKanji(first.surface), Self.isSingleKanji(second.surface),
              index == 0 || !(words[index - 1].surface.unicodeScalars.last.map(Self.isKanji) ?? false),
              index + 2 >= words.count || !(words[index + 2].surface.unicodeScalars.first.map(Self.isKanji) ?? false) else { return 0 }
        return values[first.ruby + second.ruby + "\t" + first.surface + second.surface + "\t" + Self.joinedMark] ?? 0
    }

    private static func startsWithHiragana(_ text: String) -> Bool {
        text.unicodeScalars.first.map { (0x3041...0x3096).contains($0.value) } ?? false
    }

    private static func isSingleKanji(_ text: String) -> Bool {
        text.unicodeScalars.count == 1 && text.unicodeScalars.allSatisfy(isKanji)
    }

    private static func isKanji(_ scalar: Unicode.Scalar) -> Bool {
        (0x4E00...0x9FFF).contains(scalar.value) || scalar.value == 0x3005
    }

    /// 入力の始まりの点．前の体言の続きである割合で，点を足さない場合と混ぜる
    static func mixed(_ value: Double, attached share: Double) -> Double {
        log((1 - share) * exp(value) + share)
    }

    /// 体言の終わりになる字か(漢字・カタカナ・英数字)．ひらがなは助詞のことが多いので含めない
    private static func endsWord(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x4E00...0x9FFF, 0x3005, 0x30A1...0x30FA, 0x30FC, 0x30...0x39, 0x41...0x5A, 0x61...0x7A: true
        default: false
        }
    }

    /// 語の値と，漢字 1 字の語か，漢字の後ろに助詞が付いた 1 語(「海の」)か．データに無ければ nil
    private func share(of word: Word) -> (value: Float, isSingle: Bool, endsInKana: Bool)? {
        if let value = values[word.ruby + "\t" + word.surface] { return (value, word.surface.count == 1, false) }
        // 辞書には体言と助詞をつないだ語がある．後ろの助詞を除いて引く
        guard !word.holdsNext, let particle = Self.particles.first(where: { word.surface.hasSuffix($0.written) && word.ruby.hasSuffix($0.ruby) }) else { return nil }
        let surface = String(word.surface.dropLast(particle.written.count)), ruby = String(word.ruby.dropLast(particle.ruby.count))
        return values[ruby + "\t" + surface].map { ($0, surface.count == 1, true) }
    }

    /// 辞書で体言とつながって 1 語になっている助詞(長い順)
    private static let particles: [(written: String, ruby: String)] = [
        ("からの", "カラノ"), ("までの", "マデノ"), ("から", "カラ"), ("まで", "マデ"), ("より", "ヨリ"), ("には", "ニハ"), ("では", "デハ"), ("とは", "トハ"),
        ("にも", "ニモ"), ("でも", "デモ"), ("への", "ヘノ"), ("での", "デノ"), ("との", "トノ"), ("の", "ノ"), ("が", "ガ"), ("を", "ヲ"), ("に", "ニ"),
        ("は", "ハ"), ("と", "ト"), ("も", "モ"), ("で", "デ"), ("へ", "ヘ"), ("や", "ヤ"), ("か", "カ"),
    ]
}
