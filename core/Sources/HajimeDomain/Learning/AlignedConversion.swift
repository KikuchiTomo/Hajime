/// 変換した文を，読みのどこに当たるかがわかる細かい並びに分けたもの(文脈学習．R-33)．
///
/// 語の終わりと頭のかなは読みと 1 字ずつ対応するので 1 字ずつに分け，残り(漢字など)は 1 つにまとめる
/// (「会いたい」(あいたい)→「会」(あ)「い」「た」「い」)．漢字の中は分けない
public struct AlignedConversion: Sendable {
    /// 文の一部と，その読みの長さ．語か文節ひとつに当たる
    public struct Piece: Sendable, Equatable {
        public var text: String
        public var readingCount: Int
        /// 読みの表記か(記号・絵文字・連想の語などでないか)．違う所は記録にも書き換えにも使わない
        public var isNotation: Bool
        /// 固有名詞なら，その種類
        public var nameKind: NameKind?

        public init(text: String, readingCount: Int, isNotation: Bool = true, nameKind: NameKind? = nil) {
            self.nameKind = nameKind
            self.text = text
            self.readingCount = readingCount
            self.isNotation = isNotation
        }
    }

    struct Atom: Equatable {
        var text: String
        var readingStart: Int
        var readingCount: Int
        /// 語か文節の頭か
        var startsPiece: Bool
        var isNotation: Bool
        var nameKind: NameKind?

        var readingEnd: Int { readingStart + readingCount }
    }

    let reading: [Character]
    private(set) var atoms: [Atom]
    /// 並びの頭の字．記録の多くの行を，文に無いものとしてすぐ除くのに使う
    private let heads: Set<Character>

    /// pieces の読みの長さの合計が読みの長さと合わなければ nil
    public init?(pieces: [Piece], reading: String) {
        let characters = Array(reading)
        guard !characters.isEmpty, pieces.allSatisfy({ $0.readingCount >= 0 && !$0.text.isEmpty }),
              pieces.reduce(0, { $0 + $1.readingCount }) == characters.count else { return nil }
        self.reading = characters
        var atoms: [Atom] = []
        var position = 0
        for piece in pieces {
            let text = Array(piece.text), range = position..<(position + piece.readingCount)
            position = range.upperBound
            let slice = Array(characters[range])
            var head = 0
            while head < text.count, head < slice.count, text[head] == slice[head], CorrectionNeighbor.isHiragana(text[head]) { head += 1 }
            var tail = 0
            while tail < text.count - head, tail < slice.count - head, text[text.count - 1 - tail] == slice[slice.count - 1 - tail],
                  CorrectionNeighbor.isHiragana(text[text.count - 1 - tail]) { tail += 1 }
            let first = atoms.count
            func append(_ text: String, _ start: Int, _ count: Int) {
                atoms.append(Atom(text: text, readingStart: range.lowerBound + start, readingCount: count, startsPiece: atoms.count == first, isNotation: piece.isNotation, nameKind: piece.nameKind))
            }
            for index in 0..<head { append(String(text[index]), index, 1) }
            if text.count > head + tail || slice.count > head + tail {
                // 漢字などの部分．片方だけが空(読みの無い字，字にならない読み)でも，位置がずれないように入れる
                append(String(text[head..<(text.count - tail)]), head, slice.count - head - tail)
            }
            for index in (0..<tail).reversed() { append(String(text[text.count - 1 - index]), slice.count - 1 - index, 1) }
        }
        self.atoms = atoms
        heads = Set(atoms.compactMap(\.text.first))
    }

    /// 読みの position より前の文字
    func text(before position: Int) -> String { atoms.prefix { $0.readingStart < position }.map(\.text).joined() }

    /// 読みの position から後ろの文字
    func text(from position: Int) -> String { atoms.drop { $0.readingStart < position }.map(\.text).joined() }

    /// 表記の頭の字から始まる所があるか
    func mayContain(_ text: String) -> Bool { text.first.map(heads.contains) ?? false }

    /// その読みで，その表記になっている所
    func ranges(text: String, reading: String) -> [Range<Int>] {
        guard let first = text.first, heads.contains(first) else { return [] }
        let target = Array(text)
        return atoms.indices.compactMap { index in
            guard atoms[index].text.first == first else { return nil }
            var matched = 0, next = index
            while matched < target.count, next < atoms.count {
                let part = Array(atoms[next].text)
                guard target[matched...].starts(with: part) else { return nil }
                matched += part.count
                next += 1
            }
            let range = atoms[index].readingStart..<atoms[next - 1].readingEnd
            return matched == target.count && String(self.reading[range]) == reading ? range : nil
        }
    }

    /// atoms の index から始まり，読みの range をちょうど覆う所の文字．range の端が漢字などの並びの途中なら nil．
    func text(from index: Int, coveringReading range: Range<Int>) -> String? {
        var text = "", next = index
        while next < atoms.count, atoms[next].readingEnd <= range.upperBound, atoms[next].isNotation {
            text += atoms[next].text
            next += 1
        }
        guard next > index, atoms[next - 1].readingEnd == range.upperBound, !text.isEmpty else { return nil }
        return text
    }

    /// 読みの range が 1 つの種類の固有名詞なら，その種類．敬称か役職が続けば，カタカナの語(「ケンジさん」)と
    /// 地名(「福島部長」)も人名とみる．ひらがなと漢字の一般の語は含めない(「みなさん」「皆さん」を「美奈さん」にしないため)
    func nameKind(in range: Range<Int>) -> NameKind? {
        nameKind(in: range, precedesSuffix: precedesPersonSuffix(range.upperBound))
    }

    /// 敬称か役職が続くか(range.upperBound での precedesPersonSuffix の値)を求め済みのとき
    func nameKind(in range: Range<Int>, precedesSuffix: Bool) -> NameKind? {
        let covered = atoms.filter { $0.readingStart >= range.lowerBound && $0.readingEnd <= range.upperBound }
        if precedesSuffix, !covered.isEmpty,
           covered.allSatisfy({ $0.nameKind != nil || ($0.text.count > 1 && $0.text.allSatisfy { KanaWidth.isKatakana($0) || $0 == "ー" }) }) { return .person }
        guard let kind = covered.first?.nameKind, covered.allSatisfy({ $0.nameKind == kind }) else { return nil }
        return kind
    }

    /// 読みの position から敬称か役職が続くか
    func precedesPersonSuffix(_ position: Int) -> Bool {
        let following = text(from: position)
        return DefaultSettings.personSuffixes.contains(where: following.hasPrefix)
    }

    /// 直しを当てた所の字を，選んだ表記に替えたもの
    func replacing(_ matches: [CorrectionIndex.Match]) -> AlignedConversion {
        guard !matches.isEmpty else { return self }
        var result = self
        for match in matches {
            guard let first = result.atoms.firstIndex(where: { $0.readingStart == match.range.lowerBound && $0.readingCount > 0 }),
                  let last = result.atoms.lastIndex(where: { $0.readingEnd == match.range.upperBound }), first <= last else { continue }
            let atom = Atom(text: match.record.chosen, readingStart: match.range.lowerBound, readingCount: match.range.count,
                            startsPiece: result.atoms[first].startsPiece, isNotation: true, nameKind: result.atoms[first].nameKind)
            result.atoms.replaceSubrange(first...last, with: [atom])
        }
        return result
    }

    /// その読みで，その表記になっている所があるか
    /// - Parameter limit: 見る範囲．nil なら文の全体
    public func contains(text: String, reading: String, within limit: Range<Int>? = nil) -> Bool {
        ranges(text: text, reading: reading).contains { limit?.overlaps($0) ?? true }
    }

    /// 読みの position から始まるかな 1 字．かなでなければ空
    func kana(at position: Int) -> String {
        guard let atom = atoms.first(where: { $0.readingStart == position }), atom.readingCount == 1, atom.text.count == 1,
              atom.text.allSatisfy(CorrectionNeighbor.isHiragana) else { return "" }
        return atom.text
    }
}

extension AlignedConversion: CustomStringConvertible, CustomDebugStringConvertible {
    // 文は入力内容なので，ログには長さだけを出す
    public var description: String { "AlignedConversion(readingCount: \(reading.count), atoms: \(atoms.count))" }
    public var debugDescription: String { description }
}

extension AlignedConversion.Piece: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String { "Piece(readingCount: \(readingCount), length: \(text.count))" }
    public var debugDescription: String { description }
}
