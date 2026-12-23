import Foundation

/// 語の意味と同音異義語の使い分けの辞書(R-08)．japanese-usage-dictionary(data/usage/usage_dict.txt)の行を読む．
///
/// 行は「読み<タブ>語<タブ>活用<タブ>説明<タブ>品詞」．品詞の列は無くてもよい(tools/usage/gen/annotate_pos.rb が足す)．
/// 説明の中の意味の区切りは「\n」の 2 文字で書かれている．
/// 6 列目が「上書き」の行は，先に読んだ同じ読みと語の行を置き換える(取ってきた usage_dict.txt に手を加えずに説明を直すため)．
/// 同じ読みの語が 1 つだけの行(同音異義語の無い語)は，意味だけを示す．
/// 活用した形(「撮った」)にも当てはまるよう，語の漢字の部分(「撮」)と，送り仮名を除いた読み(「と」)で引く(UsageGuide.Homophone)
public struct UsageDictionary: Sendable, Equatable {
    struct Entry: Sendable, Equatable {
        /// 送り仮名を除いた読み
        var reading: String
        /// 辞書の読み(同じ読みの語の組の見出し)
        var groupReading: String
        /// 活用の型(「五段・カ行イ音便」．活用しない語は「*」)
        var conjugation: String
        var homophone: UsageGuide.Homophone
    }

    /// 行の中の，語を探すのに要る所(意味は読まない)
    private struct Row {
        var fields: [Substring]
        var word: String
        /// 語の漢字の部分と，送り仮名を除いた読み
        var stem: String
        var stemReading: String
        var replacesEarlier: Bool

        /// 使わない行(読みか語が無い，列が足りない，「#」で始まる)なら nil
        init?(_ line: String) {
            guard !line.hasPrefix("#") else { return nil }
            fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count >= 4, !fields[0].isEmpty, !fields[1].isEmpty else { return nil }
            word = String(fields[1])
            stem = UsageGuide.Homophone.stem(of: word)
            // 送り仮名の分だけ読みの後ろを除く(「撮る」「とる」→「と」)．語より読みが短い(当て字など)ときは読みのまま
            let okurigana = word.count - stem.count
            stemReading = fields[0].count > okurigana ? String(fields[0].dropLast(okurigana)) : String(fields[0])
            replacesEarlier = fields.count > 5 && fields[5] == UsageDictionary.replacementMark
        }

        var groupReading: Substring { fields[0] }

        var entry: Entry {
            Entry(reading: stemReading, groupReading: String(fields[0]), conjugation: String(fields[2]),
                  homophone: UsageGuide.Homophone(word: word, partOfSpeech: fields.count > 4 ? PartOfSpeech(name: fields[4]) : nil,
                                                  senses: UsageDictionary.senses(of: fields[3])))
        }
    }

    /// 辞書の中身．数 MB あるので，値の形に組み立てて持たず，引くときに行だけを読む(ファイルのまま渡せば，使う所だけがメモリーに載る)
    private let texts: [Data]
    /// 行ごとの，中身の場所(texts の番号と，行の始まり)．並びはファイルの順．置き換えた行は，置き換えた後の行の場所を持つ
    private let lines: [UInt64]
    /// (送り仮名を除いた読みと語の漢字の部分のハッシュ，行の番号)を昇順に並べたもの
    private let stems: [UInt64]
    /// (辞書の読みのハッシュ，行の番号)を昇順に並べたもの
    private let groups: [UInt64]

    public init(text: String) {
        self.init(texts: [Data(text.utf8)])
    }

    /// texts を続けて 1 つの辞書として読む．UTF-8 でないものは飛ばす．
    /// - Parameter kept: 引くときに読む中身(texts と同じ並びで，同じ中身．ファイルのまま引くため)．省けば texts を持つ
    public init(texts: [Data], kept: [Data]? = nil) {
        var lines: [UInt64] = [], stems: [UInt64] = [], groups: [UInt64] = []
        for (number, text) in texts.enumerated() {
            guard String(data: text, encoding: .utf8) != nil else { continue }
            text.withUnsafeBytes { bytes in
                var start = 0
                while start < bytes.count {
                    let end = Self.lineEnd(in: bytes, from: start)
                    defer { start = end + 1 }
                    guard end > start, let row = Row(String(decoding: UnsafeRawBufferPointer(rebasing: bytes[start..<end]), as: UTF8.self)) else { continue }
                    let place = UInt64(number) << 32 | UInt64(start)
                    let group = Self.hash(row.groupReading)
                    if row.replacesEarlier, let earlier = Self.row(sameAs: row, group: group, groups: groups, lines: lines, texts: texts) {
                        lines[earlier] = place
                        continue
                    }
                    groups.append(group << 32 | UInt64(lines.count))
                    if !row.stemReading.isEmpty { stems.append(Self.stemHash(reading: row.stemReading, word: row.stem) << 32 | UInt64(lines.count)) }
                    lines.append(place)
                }
            }
        }
        self.texts = kept ?? texts
        self.lines = lines
        self.stems = stems.sorted()
        self.groups = groups.sorted()
    }

    /// 先に読んだ行を置き換える行の印(6 列目)
    private static let replacementMark = "上書き"

    /// 先に読んだ，同じ読みと語の行の番号．無ければ nil(groups はまだファイルの順)
    private static func row(sameAs row: Row, group: UInt64, groups: [UInt64], lines: [UInt64], texts: [Data]) -> Int? {
        guard !row.stemReading.isEmpty else { return nil }
        return groups.lazy.filter { $0 >> 32 == group }.map { Int($0 & UInt64(UInt32.max)) }.first {
            guard let earlier = Self.row(at: lines[$0], in: texts) else { return false }
            return earlier.groupReading == row.groupReading && earlier.word == row.word
        }
    }

    private static func lineEnd(in bytes: UnsafeRawBufferPointer, from start: Int) -> Int {
        var end = start
        while end < bytes.count, bytes[end] != UInt8(ascii: "\n"), bytes[end] != UInt8(ascii: "\r") { end += 1 }
        return end
    }

    private static func row(at place: UInt64, in texts: [Data]) -> Row? {
        texts[Int(place >> 32)].withUnsafeBytes { bytes in
            let start = Int(place & UInt64(UInt32.max))
            guard start < bytes.count else { return nil }
            return Row(String(decoding: UnsafeRawBufferPointer(rebasing: bytes[start..<lineEnd(in: bytes, from: start)]), as: UTF8.self))
        }
    }

    private static func hash(_ text: some StringProtocol) -> UInt64 { FingerprintTable.mix(FingerprintTable.key(text.utf8)) >> 32 }

    private static func stemHash(reading: some StringProtocol, word: some StringProtocol) -> UInt64 {
        FingerprintTable.mix(FingerprintTable.key(word.utf8, after: FingerprintTable.key(FingerprintTable.key(reading.utf8), adding: UInt8(ascii: "\t")))) >> 32
    }

    /// table の中で，ハッシュが同じ行の番号(ファイルの順)．別の字のハッシュが重なることがあるので，使う側で字を比べる
    private static func rows(for hash: UInt64, in table: [UInt64]) -> [Int] {
        var low = 0, high = table.count
        while low < high {
            let middle = (low + high) / 2
            if table[middle] >> 32 < hash { low = middle + 1 } else { high = middle }
        }
        var rows: [Int] = []
        while low < table.count, table[low] >> 32 == hash {
            rows.append(Int(table[low] & UInt64(UInt32.max)))
            low += 1
        }
        return rows
    }

    public var isEmpty: Bool { lines.isEmpty }

    /// 文節の候補 text(読み reading)に当てはまる語の意味と使い分け．同じ読みのほかの語が無ければ others は空．
    /// 候補が語の漢字の部分で始まり，その後ろ(送り仮名や助詞)が読みの後ろと同じで，語の活用した形として合うときだけ当てはめる
    /// (「撮った」「とった」は「撮る」に当て，「足跡」「あしあと」は「足」に当てない)．
    /// 漢字の部分が同じ語がいくつか当てはまるときは，送り仮名が長く合う語にする(「動かした」は「動かす」，「動かない」は「動く」)
    public func note(for text: String, reading: String) -> HomophoneNote? {
        // 語の漢字の部分の後ろ(送り仮名や助詞)は，候補と読みで同じ字になる．後ろから同じ字を 1 字ずつ除いた残りが，漢字の部分とその読みの行を引く
        var candidates: [Int] = []
        var word = text[...], stemReading = reading[...]
        while !stemReading.isEmpty {
            candidates += Self.rows(for: Self.stemHash(reading: stemReading, word: word), in: stems)
            guard let last = word.last, last == stemReading.last else { break }
            word.removeLast()
            stemReading.removeLast()
        }
        // ファイルの順に当てはめる(送り仮名が同じ長さだけ合うときは，先の行にするため)
        var best: (entry: Row, match: Int)?
        for index in candidates.sorted() {
            guard let entry = Self.row(at: lines[index], in: texts) else { continue }
            let stem = entry.stem
            guard text.hasPrefix(stem), reading.hasPrefix(entry.stemReading) else { continue }
            let rest = text.dropFirst(stem.count)
            guard rest == reading.dropFirst(entry.stemReading.count),
                  let match = Self.okuriganaMatch(word: entry.word, stem: stem, conjugation: entry.fields[2], rest: rest) else { continue }
            // 同じ長さなら先の行
            if match > best?.match ?? -1 { best = (entry, match) }
        }
        guard let hit = best?.entry.entry else { return nil }
        let others = Self.rows(for: Self.hash(hit.groupReading), in: groups).compactMap { Self.row(at: lines[$0], in: texts) }
            .filter { $0.groupReading == hit.groupReading && $0.word != hit.homophone.word }.map(\.word)
        return HomophoneNote(word: hit.homophone.word, partOfSpeech: hit.homophone.partOfSpeech, senses: hit.homophone.senses, others: others)
    }

    /// 候補の漢字の部分の後ろ(rest)が語の形として合うとき，送り仮名の合う長さ．合わなければ nil．
    /// 活用しない語は送り仮名がすべて rest の頭にあるときに合う．活用する語は送り仮名の最後の字を除いた部分(「動かす」の「か」)が
    /// rest の頭にあるときに合い，五段の動詞なら次の字が最後の字と同じ行(「動く」なら「か」「き」…)か音便(い・っ・ん)のときだけにする
    private static func okuriganaMatch(word: String, stem: String, conjugation: Substring, rest: Substring) -> Int? {
        let okurigana = word.dropFirst(stem.count)
        guard let last = okurigana.last else { return 0 }
        guard conjugation != "*" else { return rest.hasPrefix(okurigana) ? okurigana.count : nil }
        let fixed = okurigana.dropLast()
        guard rest.hasPrefix(fixed) else { return nil }
        if conjugation.hasPrefix("五段"), let next = rest.dropFirst(fixed.count).first, let row = godanRows[last],
           !row.contains(next), !"いっん".contains(next) {
            return nil
        }
        return fixed.count
    }

    /// 五段の動詞の終わりの字ごとの，活用で続く字の行(「う」はワ行で活用する．「会わない」)
    private static let godanRows: [Character: String] = [
        "う": "わいうえお", "く": "かきくけこ", "ぐ": "がぎぐげご", "す": "さしすせそ", "つ": "たちつてと",
        "ぬ": "なにぬねの", "ぶ": "ばびぶべぼ", "む": "まみむめも", "る": "らりるれろ",
    ]

    /// 説明の意味と，それぞれの使い方の例．辞書の順に，設定で選べる数の上限(DefaultSettings.meaningSenseLimitRange)まで．
    /// 番号(「1. 」)と，頭の注記(「〈「取る」とも〉」．番号の後ろにあるものも)を除き，意味のあとのかぎ括弧(「写真を撮る」)を例として分ける．
    /// 意味の終わりの句点は除く．「※」で始まる補足の行は飛ばす．意味が 1 つも取れなければ説明をそのまま意味にする
    static func senses(of description: Substring) -> [HomophoneNote.Sense] {
        var senses: [HomophoneNote.Sense] = []
        for line in description.components(separatedBy: "\\n") where senses.count < DefaultSettings.meaningSenseLimitRange.upperBound {
            let (notes, text) = Self.separatingNotes(from: line)
            guard !text.isEmpty, !text.hasPrefix("※") else { continue }
            var meaning = text
            var example: String?
            // 句点のあとのかぎ括弧だけを例にする(意味の中のかぎ括弧は意味に残し，その後ろの例を探す)
            if let open = text.indices.dropFirst().first(where: { text[$0] == "「" && text[text.index(before: $0)] == "。" }),
               let close = Self.closingBracket(in: text[open...]) {
                meaning = text[..<open]
                example = String(text[text.index(after: open)..<close])
            }
            while meaning.last == "。" || meaning.last == " " { meaning = meaning.dropLast() }
            guard !meaning.isEmpty else { continue }
            // 決まった言い回しでの意味(「〈「口を利く」の形で〉しゃべる」)は，言い回しが見えないと取り違えるので，例が無ければ言い回しを例にする
            if example == nil { example = notes.lazy.compactMap(Self.phrase).first }
            senses.append(HomophoneNote.Sense(meaning: String(meaning), example: example))
        }
        return senses.isEmpty ? [HomophoneNote.Sense(meaning: String(description))] : senses
    }

    /// 説明の 1 行の頭から，番号(「2. 」)と注記(「〈「観る」とも〉」「〈文語〉」)を分ける．注記は出さないが，書かれた順に返す
    private static func separatingNotes(from line: String) -> (notes: [Substring], text: Substring) {
        var notes: [Substring] = []
        var text = Substring(line)
        while true {
            text = text.drop { $0 == " " }
            let digits = text.prefix { $0.isASCII && $0.isNumber }
            if !digits.isEmpty, text.dropFirst(digits.count).hasPrefix(". ") {
                text = text.dropFirst(digits.count + 2)
            } else if text.hasPrefix("〈"), let end = text.firstIndex(of: "〉") {
                notes.append(text[text.index(after: text.startIndex)..<end])
                text = text[text.index(after: end)...]
            } else {
                return (notes, text)
            }
        }
    }

    /// 注記が決まった言い回しを示すもの(「「口を利く」の形で」「主に「ほらを吹く」として」)なら，その言い回し
    private static func phrase(in note: Substring) -> String? {
        guard let open = note.firstIndex(of: "「"), let close = closingBracket(in: note[open...]) else { return nil }
        let rest = note[note.index(after: close)...]
        guard rest.hasPrefix("として") || rest.hasPrefix("の形で") else { return nil }
        return String(note[note.index(after: open)..<close])
    }

    /// text の頭の「に対応する」の位置．中に入れ子のかぎ括弧があっても数えて合わせる
    private static func closingBracket(in text: Substring) -> Substring.Index? {
        var depth = 0
        for index in text.indices {
            switch text[index] {
            case "「": depth += 1
            case "」":
                depth -= 1
                if depth == 0 { return index }
            default: break
            }
        }
        return nil
    }
}
