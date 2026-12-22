extension Candidate {
    /// 直した変換の記録を当てた候補(文脈学習．R-33)．当てた所だけを選んだ表記に替え，語の並びと末尾の語も合わせて直す．
    /// エンジンの候補ではなくなるので，確定しても変換エンジンの学習には渡さない(自分で出した字で学習を強めないため)
    func applying(_ matches: [CorrectionIndex.Match], to sentence: AlignedConversion) -> Candidate {
        var result = self
        result.text = Self.text(of: sentence, replacing: matches)
        result.origin = .combined
        result.learnedParts = []
        result.isLearned = false
        result.trailingWord = trailingWord.flatMap { trailing in
            // 末尾の語の読みの中だけで替わっていれば，語の字数を合わせる．語の頭をまたいで替わっていれば，末尾の語は分からなくなる
            let start = readingCount - trailing.readingCount
            guard matches.allSatisfy({ $0.range.upperBound <= start || $0.range.lowerBound >= start }) else { return nil }
            let delta = matches.filter { $0.range.lowerBound >= start }
                .reduce(0) { $0 + $1.record.chosen.count - sentence.text(from: $1.range.lowerBound, to: $1.range.upperBound).count }
            return TrailingWord(readingCount: trailing.readingCount, textCount: trailing.textCount + delta)
        }
        result.words = matches.reversed().reduce(words) { words, match in Self.words(words, replacing: match) ?? [] }
        return result
    }

    private static func text(of sentence: AlignedConversion, replacing matches: [CorrectionIndex.Match]) -> String {
        var text = "", position = 0
        for match in matches {
            text += sentence.text(from: position, to: match.range.lowerBound) + match.record.chosen
            position = match.range.upperBound
        }
        return text + sentence.text(from: position, to: sentence.reading.count)
    }

    /// 直しを当てた所にかかる語を，選んだ表記にした 1 つの語にする．語の中で位置を決められなければ nil
    private static func words(_ words: [Word], replacing match: CorrectionIndex.Match) -> [Word]? {
        var position = 0, covered: [(index: Int, start: Int)] = []
        for (index, word) in words.enumerated() {
            let range = position..<(position + word.readingCount)
            position = range.upperBound
            if range.overlaps(match.range) { covered.append((index, range.lowerBound)) }
        }
        guard let first = covered.first, let last = covered.last,
              let head = words[first.index].text.prefixOfReading(match.range.lowerBound - first.start) else { return nil }
        let end = last.start + words[last.index].readingCount
        guard let tail = words[last.index].text.suffixOfReading(end - match.range.upperBound) else { return nil }
        var merged = words[first.index]
        merged.text = head + match.record.chosen + tail
        merged.readingCount = end - first.start
        merged.endsWithParticle = words[last.index].endsWithParticle
        merged.endsWithSentenceFinalParticle = words[last.index].endsWithSentenceFinalParticle
        merged.endsWithSokuon = words[last.index].endsWithSokuon
        merged.endsWithInflectedWord = words[last.index].endsWithInflectedWord
        merged.cannotModifyNoun = words[last.index].cannotModifyNoun
        return Array(words[..<first.index]) + [merged] + words[(last.index + 1)...]
    }
}

extension AlignedConversion {
    /// 読みの start から end の手前までの文字
    func text(from start: Int, to end: Int) -> String {
        atoms.filter { $0.readingStart >= start && $0.readingStart < end }.map(\.text).joined()
    }
}

extension String {
    /// 先頭の count 字(読みと 1 字ずつ対応するかな)．かなでなければ nil
    fileprivate func prefixOfReading(_ count: Int) -> String? {
        let head = prefix(count)
        return head.count == count && head.allSatisfy(CorrectionNeighbor.isHiragana) ? String(head) : nil
    }

    fileprivate func suffixOfReading(_ count: Int) -> String? {
        let tail = suffix(count)
        return tail.count == count && tail.allSatisfy(CorrectionNeighbor.isHiragana) ? String(tail) : nil
    }
}

extension CorrectionIndex {
    /// 読み全体の候補に，直した変換の記録を当てる．当てる所が無ければ nil．
    /// 語の並びが読み全体を覆わない候補は，読みのどこに当たるか分からないので当てない
    public func corrected(_ candidate: Candidate, reading: String, leading: String = "") -> Candidate? {
        guard !isEmpty, candidate.readingCount == reading.count, let sentence = AlignedConversion(candidate, reading: reading) else { return nil }
        let matches = self.matches(in: sentence, leading: leading)
        return matches.isEmpty ? nil : candidate.applying(matches, to: sentence)
    }
}

extension AlignedConversion {
    /// 候補の語の並びから作る．並びが読み全体を覆わなければ，候補全体を 1 つの語とみる(前後のかなだけが読みと対応する)
    public init?(_ candidate: Candidate, reading: String) {
        self.init(pieces: Self.pieces(of: candidate), reading: reading)
    }

    /// 候補の語の並び．並びが候補の読みと文字を覆わなければ，候補全体を 1 つにしたもの
    public static func pieces(of candidate: Candidate) -> [Piece] {
        let isNotation = candidate.isNotation
        let pieces = ClauseSplitter.pieces(of: candidate.words).filter { !$0.text.isEmpty || $0.readingCount > 0 }
        guard !pieces.isEmpty, pieces.reduce(0, { $0 + $1.readingCount }) == candidate.readingCount, pieces.map(\.text).joined() == candidate.text else {
            return [Piece(text: candidate.text, readingCount: candidate.readingCount, isNotation: isNotation)]
        }
        // 固有名詞の語の中に収まる所に，その種類の印を付ける
        var names: [(range: Range<Int>, kind: NameKind)] = []
        var position = 0
        for word in candidate.words {
            if let kind = word.nameKind { names.append((position..<(position + word.readingCount), kind)) }
            position += word.readingCount
        }
        position = 0
        return pieces.map { piece in
            let range = position..<(position + piece.readingCount)
            position = range.upperBound
            let kind = names.first { $0.range.lowerBound <= range.lowerBound && range.upperBound <= $0.range.upperBound }?.kind
            return Piece(text: piece.text, readingCount: piece.readingCount, isNotation: isNotation, nameKind: kind)
        }
    }
}

extension Candidate {
    /// 読みの表記のひとつか(その読みをいつ変換しても同じ字になる候補か)
    public var isNotation: Bool {
        switch origin {
        // 打ち間違いを直した読みの候補(.correction)と再変換の別の読みの候補(.otherReading)は，別の読みの表記．覚えると，次から打ったとおりの読みに別の読みの字が先に出る
        case .symbol, .emoji, .association, .command, .correction, .otherReading: false
        // 英字と半角カタカナへの変換は，その場の書式で，次も同じにしたいとは限らない
        case .variant(let variant): variant == .hiragana || variant == .katakana
        case .engine, .asTyped, .romajiReading, .sentencePart, .combined, .userDictionary: true
        }
    }
}
