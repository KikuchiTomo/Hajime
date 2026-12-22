/// 確定した語句に，打ち間違いらしい所があるかを決める(R-33)．あれば，1 回の確定では学ばせない．
///
/// 見るのは次の 2 つ．どちらも打ち間違いだと決めるものではなく，学ぶのを 2 回目の確定まで待つためだけに使う
/// - 読みのかなのすぐ後ろに短い英小文字が残っている(「お願いしmす」「でsう」)
/// - かな 1 字を，打ち間違いで入れ替わる字に替える・重なった字を消す・隣と入れ替えると，文字のつながりがはっきり自然になる
///   (「お疲れ様でそ」→「お疲れ様です」)．言語モデルが無いときは見ない
public struct PhraseTypoCheck: Sendable {
    private let model: CharacterNGramModel?

    public init(model: CharacterNGramModel?) {
        self.model = model
    }

    /// 語句を作る辞書の語ひとつ
    public struct Word: Sendable, Equatable {
        public var text: String
        /// 読み(ひらがな)
        public var reading: String

        public init(text: String, reading: String) {
            self.text = text
            self.reading = reading
        }
    }

    /// 打ち間違いらしい所があるか
    /// - Parameter words: 文の中の順の語．長いかなの語(「ひつまぶし」「ぐぐって」)の中は，その語として成り立つので見ない
    public func looksMistyped(_ words: [Word]) -> Bool {
        Self.hasStrayLetters(words) || gainOfBestFix(words) > DefaultSettings.phraseTypoGain
    }

    /// 1 つの語として学んだ語句に，打ち間違いらしい所があるか．中の辞書の語は分からないので，すべてのかなを見て，漢字をかなに戻した形は見ない
    public func looksMistyped(phrase text: String, reading: String) -> Bool {
        if Self.hasStrayLetters([Word(text: text, reading: reading)]) { return true }
        guard let model else { return false }
        let characters = Array(text)
        return gainOfBestEdit(characters, at: Array(characters.indices), model: model) > DefaultSettings.phraseTypoGain
    }

    /// 読みのかなのすぐ後ろに，短い英小文字がそのまま残っているか(英単語や略語になっていれば，打ち間違いとみない)
    private static func hasStrayLetters(_ words: [Word]) -> Bool {
        let reading = Array(words.map(\.reading).joined()), text = words.map(\.text).joined()
        var index = 0
        while index < reading.count {
            guard Self.isLowercaseLetter(reading[index]) else { index += 1; continue }
            let start = index
            while index < reading.count, Self.isLowercaseLetter(reading[index]) { index += 1 }
            if start > 0, Self.isHiragana(reading[start - 1]), index - start <= DefaultSettings.maximumStrayLetters,
               text.contains(String(reading[start..<index])) { return true }
        }
        return false
    }

    /// 1 か所を直したときに，文字のつながりの点(自然対数)がいちばん増える量．増えなければ 0．
    /// 打ち間違えたかなは，短い漢字の語に変わっていることがある(「すみませ線」「おはよう5歳ます」)ので，短い語をかなに戻した形も見る
    private func gainOfBestFix(_ words: [Word]) -> Double {
        guard let model else { return 0 }
        let texts = words.map { Array($0.text) }
        let sentence = texts.flatMap { $0 }
        var positions: [Int] = []
        var start = 0
        for word in texts {
            if word.count < DefaultSettings.minimumTrustedKanaWordLength || !word.allSatisfy(Self.isHiragana) { positions += Array(start..<(start + word.count)) }
            start += word.count
        }
        var best = gainOfBestEdit(sentence, at: positions, model: model)
        let current = Self.score(sentence, model: model)
        start = 0
        for (word, text) in zip(words, texts) {
            defer { start += text.count }
            let reading = Array(word.reading)
            guard start > 0, reading != text, reading.count < DefaultSettings.minimumTrustedKanaWordLength, reading.allSatisfy(Self.isHiragana) else { continue }
            let kana = Array(sentence[..<start]) + reading + Array(sentence[(start + text.count)...])
            best = max(best, Self.score(kana, model: model) - current + gainOfBestEdit(kana, at: Array(start..<(start + reading.count)), model: model))
        }
        return best
    }

    /// 文は句点で終わるものとして見る
    private static func score(_ text: [Character], model: CharacterNGramModel) -> Double {
        Double(model.logProbability(of: String(text) + "。", countsEnd: false))
    }

    /// 後ろの字の点は，前の「次数 − 1」字までで決まるので，直した所のまわりだけを比べる
    private func gainOfBestEdit(_ text: [Character], at positions: [Int], model: CharacterNGramModel) -> Double {
        let reach = model.order - 1
        let sentence = text + ["。"]
        func score(_ middle: [Character], from start: Int, to end: Int) -> Double {
            let tail = sentence[end..<min(end + reach, sentence.count)]
            return Double(model.logProbability(of: String(middle + tail), after: String(sentence[..<start].suffix(reach)), countsEnd: false))
        }
        var best = 0.0
        // 文を区切って確定すると助詞から始まる(「と思ったが」)．頭の字は，前の文字が分からず不自然に見えるので調べない
        for index in positions where index > 0 && Self.isHiragana(text[index]) {
            let current = score([text[index]], from: index, to: index + 1)
            // まわりのつながりが自然なら，どう直しても大きくは増えない
            guard -current > DefaultSettings.phraseTypoGain else { continue }
            for replacement in Self.neighbors[text[index]] ?? [] {
                best = max(best, score([replacement], from: index, to: index + 1) - current)
            }
            if index > 0, text[index - 1] == text[index] { best = max(best, score([], from: index, to: index + 1) - current) }
            if index + 1 < text.count, Self.isHiragana(text[index + 1]), text[index] != text[index + 1] {
                best = max(best, score([text[index + 1], text[index]], from: index, to: index + 2) - score([text[index], text[index + 1]], from: index, to: index + 2))
            }
        }
        return best
    }

    private static func isHiragana(_ character: Character) -> Bool { ("ぁ"..."ん").contains(character) }
    private static func isLowercaseLetter(_ character: Character) -> Bool { ("a"..."z").contains(character) }

    /// 1 つのキーの打ち間違いで入れ替わるかな．子音か母音のどちらかが同じ字(そ → す，な → ま，あ → た)
    private static let neighbors: [Character: [Character]] = {
        let rows = ["あいうえお", "ぁぃぅぇぉ", "かきくけこ", "がぎぐげご", "さしすせそ", "ざじずぜぞ", "たちつてと", "だぢづでど", "なにぬねの", "はひふへほ",
                    "ばびぶべぼ", "ぱぴぷぺぽ", "まみむめも", "や　ゆ　よ", "らりるれろ", "わ　　　を"].map(Array.init)
        var result: [Character: [Character]] = [:]
        for row in rows {
            for (column, kana) in row.enumerated() where kana != "　" {
                result[kana] = (row + rows.map { $0[column] }).filter { $0 != kana && $0 != "　" }
            }
        }
        return result
    }()
}
