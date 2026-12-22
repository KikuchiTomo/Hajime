/// 利用者が直した語ひとつ(文脈学習．R-33)．変換で最初に出た表記を，別の表記に選び直して確定した記録．
///
/// 残すのは，直した語の読み，退けた表記，選んだ表記，続くかな 1 字，前後の語(短く切ったもの)，回数，日の番号だけ．
/// 確定した文そのもの，アプリから受け取った前後の文字，アプリの識別子，時刻は残さない
public struct CorrectionRecord: Sendable, Equatable {
    /// 直しのきっかけ
    public enum Source: String, Sendable, Equatable {
        /// 変換で第 1 候補でない表記を選んで確定した
        case reselected
        /// 確定を取り消して，別の表記で確定し直した
        case afterUndo
        /// 読み直しのチップで入れ替えた
        case card
    }

    /// 退けた表記を出したもの
    public enum Producer: String, Sendable, Equatable {
        /// AI を使わない探索の答えにもあった表記
        case search
        /// AI(Zenzai・jinen の合議)が選んだか作った表記．探索の答えには無かった
        case ai
    }

    public var source: Source
    /// 退けた表記を出したもの．分からない(前の版で書いた行，文の一部だけを確定したとき)なら nil．
    /// 同じ直しかを決める鍵には入れない(AI の補正がどれだけ戻されているかを見るためだけに残す)
    public var rejectedBy: Producer?
    /// 直した語の読み(かな)．続く助詞は含まない．送りがなは含む(前の版で書いた行は含まない)
    public var reading: String
    /// 最初に出ていた表記
    public var rejected: String
    /// 選び直した表記
    public var chosen: String
    /// 語に続くかな 1 字(送りがなか助詞)．無ければ空
    public var ending: String
    public var previous: CorrectionNeighbor
    public var next: CorrectionNeighbor
    /// 選んだ表記が固有名詞なら，その種類
    public var nameKind: NameKind?
    /// 選んだ回数
    public var chosenCount: Int
    /// 自動で出した表記を，別の場面で戻された回数
    public var revertedCount: Int
    /// 別の場面で，退けた表記のまま確定された回数．同じ読みの 2 つの表記を使い分けている印
    public var keptCount: Int
    /// 最初に選んだ日と最後に使った日(1970-01-01 からの日数)．時刻は持たない
    public var firstDay: Int
    public var lastDay: Int

    public init(source: Source, reading: String, rejected: String, chosen: String, ending: String = "", previous: CorrectionNeighbor = .edge,
                next: CorrectionNeighbor = .edge, nameKind: NameKind? = nil, rejectedBy: Producer? = nil, chosenCount: Int = 1, revertedCount: Int = 0, keptCount: Int = 0, firstDay: Int = 0, lastDay: Int = 0) {
        self.source = source
        self.reading = reading
        self.rejected = rejected
        self.chosen = chosen
        self.ending = ending
        self.previous = previous
        self.next = next
        self.nameKind = nameKind
        self.rejectedBy = rejectedBy
        self.chosenCount = chosenCount
        self.revertedCount = revertedCount
        self.keptCount = keptCount
        self.firstDay = firstDay
        self.lastDay = lastDay
    }

    public init(_ change: CorrectionDiff.Change, source: Source, rejectedBy: Producer? = nil) {
        self.init(source: source, reading: change.reading, rejected: change.rejected, chosen: change.chosen, ending: change.ending,
                  previous: change.previous, next: change.next, nameKind: change.nameKind, rejectedBy: rejectedBy)
    }

    /// 一覧に出す形．送りがなを含まない行は，続くかな 1 字を付ける(「はし」「端」→「はしを」「端を」)
    public var displayReading: String { reading + displayedEnding }
    public var displayRejected: String { rejected + displayedEnding }
    public var displayChosen: String { chosen + displayedEnding }
    /// 「移動します」の「し」のように，漢語に付く「する」の頭だけを付けると語にならないので，付けない
    private var displayedEnding: String {
        includesOkurigana || (["し", "す", "さ", "せ"].contains(ending) && Self.takesSuru(rejected) && Self.takesSuru(chosen)) ? "" : ending
    }

    /// 前にも後ろにも語が無い，1 語だけの入力で直したか
    public var isAlone: Bool { previous == .edge && next == .edge }

    /// 同じ場面の同じ直しかを決める鍵(読み，退けた表記，選んだ表記，続くかな，前後の語)
    public func hasSameKey(as other: CorrectionRecord) -> Bool {
        hasSameWord(as: other) && ending == other.ending && previous == other.previous && next == other.next
    }

    /// 同じ語の同じ直しか(場面は問わない)
    public func hasSameWord(as other: CorrectionRecord) -> Bool {
        reading == other.reading && rejected == other.rejected && chosen == other.chosen
    }

    /// 送りがなまで含めた，語の全体の直しか(「変える → 買える」)．前の版は送りがなを除いて書いていた(「変 → 買」，続くかな「え」)
    var includesOkurigana: Bool {
        guard reading.count > 1, rejected.count > 1, chosen.count > 1, let last = reading.last else { return false }
        return CorrectionNeighbor.isHiragana(last) && rejected.last == last && chosen.last == last
    }

    /// 送りがなを除いた形(「変える → 買える」なら「変 → 買」，続くかな「え」)．活用した形に使うのと，前の版が書いた行と比べるのに使う．
    /// 送りがなを含まない直しでは nil
    public var stem: CorrectionRecord? {
        guard includesOkurigana, let word = CorrectionDiff.word(reading: Array(reading), rejected: rejected, chosen: chosen), word.headLength == 0 else { return nil }
        var result = self
        result.reading = word.reading
        result.rejected = word.rejected
        result.chosen = word.chosen
        result.ending = String(reading.dropFirst(word.reading.count).prefix(1))
        return result
    }

    /// 語に含めた送りがな．場面の後ろの手がかり(next)は，送りがなから数えてある．送りがなを含まない直しでは空
    public var okurigana: String { stem.map { String(reading.dropFirst($0.reading.count)) } ?? "" }

    /// 「する」が付く語か(「移動」「テスト」)．ひらがなを含まない 2 字以上の表記
    static func takesSuru(_ text: String) -> Bool { text.count > 1 && !text.contains(where: CorrectionNeighbor.isHiragana) }

    /// この直しの text(退けた表記か選んだ表記)に，other の読みになるまで送りがなを補ったもの．読みが other の途中までと合わなければ nil
    private func extended(_ text: String, toReadingOf other: CorrectionRecord) -> String? {
        guard other.reading.hasPrefix(reading) else { return nil }
        let okurigana = other.reading.dropFirst(reading.count)
        return okurigana.allSatisfy(CorrectionNeighbor.isHiragana) ? text + okurigana : nil
    }

    /// other の退けた表記が，この直しで出したものなら，この直しを使う前の表記(other の読みの全体)．違えば nil．
    /// 活用した形に使ったものと，前の版が送りがなを除いて書いた行(「変 → 買」)で出したものも含む
    public func original(producing other: CorrectionRecord) -> String? {
        // 確定のたびに全部の行で呼ぶので，頭の字が違う行は先に外す
        guard reading.first == other.reading.first, chosen.first == other.rejected.first else { return nil }
        for form in [self, stem].compactMap({ $0 }) where form.extended(form.chosen, toReadingOf: other) == other.rejected {
            return form.extended(form.rejected, toReadingOf: other)
        }
        return nil
    }

    /// 同じ場面で，other が選んだ表記を別の表記に替えてしまう直しか．other を記録したら，残すとどちらが先に出るかが決まらない
    /// - Parameter scene: other を選んだ場面を，渡した送りがなから数えて求めるもの
    public func conflicts(with other: CorrectionRecord, in scene: (_ okurigana: String) -> CorrectionScene) -> Bool {
        guard previous == other.previous, other.reading.hasPrefix(reading) else { return false }
        if reading == other.reading { return chosen != other.chosen && ending == other.ending && next == scene(okurigana).next }
        let rest = String(other.reading.dropFirst(reading.count))
        return !includesOkurigana && ending == rest.prefix(1) && extended(rejected, toReadingOf: other) == other.chosen && next == scene(rest).next
    }

    /// 残してよい中身か．残せないのは，読みか表記が空か長すぎる，退けた表記と選んだ表記が同じ，制御文字を含む，数が範囲の外，のとき
    public var isStorable: Bool {
        guard Self.isStorable(reading), Self.isStorable(rejected), Self.isStorable(chosen), rejected != chosen else { return false }
        guard ending.count <= 1, Self.isStorable(ending, allowsEmpty: true) else { return false }
        for neighbor in [previous, next] {
            switch neighbor {
            case .word(let text), .weak(let text):
                guard text.count <= DefaultSettings.correctionNeighborLength, Self.isStorable(text) else { return false }
            case .edge, .unclear: break
            }
        }
        return chosenCount >= 1 && revertedCount >= 0 && keptCount >= 0 && firstDay >= 0 && lastDay >= firstDay
    }

    /// 改行とタブのほかの制御文字を含まず，長さが上限に収まるか
    private static func isStorable(_ text: String, allowsEmpty: Bool = false) -> Bool {
        guard allowsEmpty || !text.isEmpty, text.count <= DefaultSettings.maximumCorrectionTextLength else { return false }
        return text.unicodeScalars.allSatisfy { scalar in
            switch scalar.value {
            case 0x09, 0x0A, 0x0D: true
            case 0x00...0x1F, 0x7F...0x9F: false
            default: true
            }
        }
    }
}

extension CorrectionRecord: CustomStringConvertible, CustomDebugStringConvertible {
    // 読みと表記は入力内容そのものなので，ログには回数だけを出す
    public var description: String { "CorrectionRecord(chosenCount: \(chosenCount), revertedCount: \(revertedCount), keptCount: \(keptCount))" }
    public var debugDescription: String { description }
}

/// 直した変換の記録のデータ(文脈学習．R-33)．1 行が 1 つの直しで，行の数に上限がある．
/// 値の計算だけを持ち，ファイルの読み書きは CorrectionLedgerStoring の実装が行う
public struct CorrectionLedger: Sendable, Equatable {
    /// 変えた行ひとつ．undo に渡すと元に戻る
    public struct Change: Sendable, Equatable {
        /// 変える前の行．新しく足したときは nil
        fileprivate var before: CorrectionRecord?
        /// 変えたあとの行．消したときは nil
        fileprivate var after: CorrectionRecord?
        /// 上限を超えて捨てた行
        fileprivate var evicted: [CorrectionRecord] = []
    }

    public private(set) var records: [CorrectionRecord]

    public init() {
        records = []
    }

    public var isEmpty: Bool { records.isEmpty }

    /// 直しを 1 つ記録する．同じ鍵(読み，退けた表記，選んだ表記，続くかな，前後の語)の行があれば，回数を足して最後の日を day にする．
    /// 無ければ行を足す．上限を超えたら，最後の日が古く，回数の少ない行から捨てる．
    /// 残せない中身(CorrectionRecord.isStorable が false)なら何もせず nil を返す
    /// - Returns: undo に渡すと元に戻せる値
    @discardableResult
    public mutating func record(_ correction: CorrectionRecord, day: Int) -> Change? {
        var added = correction
        added.firstDay = day
        added.lastDay = day
        guard added.isStorable else { return nil }
        if let index = records.firstIndex(where: { $0.hasSameKey(as: added) }) {
            let before = records[index]
            merge(added, into: index)
            return Change(before: before, after: records[index])
        }
        records.append(added)
        return Change(before: nil, after: added, evicted: evict())
    }

    /// 行ひとつを変える(nil なら消す)．同じ行が無いか，残せない中身なら何もせず nil を返す
    @discardableResult
    public mutating func change(_ record: CorrectionRecord, to new: CorrectionRecord?) -> Change? {
        guard new != record, new?.isStorable ?? true, let index = records.firstIndex(of: record) else { return nil }
        if let new { records[index] = new } else { records.remove(at: index) }
        return Change(before: record, after: new)
    }

    /// 同じ鍵の行に回数と日を足す
    private mutating func merge(_ added: CorrectionRecord, into index: Int) {
        func sum(_ a: Int, _ b: Int) -> Int { a.addingReportingOverflow(b).overflow ? Int.max : a + b }
        records[index].chosenCount = sum(records[index].chosenCount, added.chosenCount)
        records[index].revertedCount = sum(records[index].revertedCount, added.revertedCount)
        records[index].keptCount = sum(records[index].keptCount, added.keptCount)
        records[index].firstDay = min(records[index].firstDay, added.firstDay)
        records[index].lastDay = max(records[index].lastDay, added.lastDay)
        records[index].source = added.source
        records[index].nameKind = added.nameKind ?? records[index].nameKind
        records[index].rejectedBy = added.rejectedBy ?? records[index].rejectedBy
    }

    /// 変えた行を元に戻す．そのあとで同じ行がさらに変わっていたら，その行は戻さない
    public mutating func undo(_ change: Change) {
        if let after = change.after {
            guard let index = records.firstIndex(of: after) else { return }
            if let before = change.before {
                records[index] = before
            } else {
                records.remove(at: index)
            }
        } else if let before = change.before, !records.contains(where: { $0.hasSameKey(as: before) }) {
            records.append(before)
        }
        records.append(contentsOf: change.evicted.filter { evicted in !records.contains { $0.hasSameKey(as: evicted) } })
    }

    /// matches に合う行を消す
    /// - Returns: 消した行の数
    @discardableResult
    public mutating func remove(where matches: (CorrectionRecord) -> Bool) -> Int {
        let count = records.count
        records.removeAll(where: matches)
        return count - records.count
    }

    /// 上限を超えた分を，最後の日が古く，回数の少ない行から捨てる．同じなら先に足した行から捨てる
    private mutating func evict() -> [CorrectionRecord] {
        let excess = records.count - DefaultSettings.maximumCorrectionRecords
        guard excess > 0 else { return [] }
        let order = records.indices.sorted { left, right in
            let (a, b) = (records[left], records[right])
            return (a.lastDay, a.chosenCount, left) < (b.lastDay, b.chosenCount, right)
        }
        let dropped = Set(order.prefix(excess))
        let evicted = dropped.sorted().map { records[$0] }
        records = records.indices.filter { !dropped.contains($0) }.map { records[$0] }
        return evicted
    }
}

extension CorrectionLedger: CustomStringConvertible, CustomDebugStringConvertible {
    // 行の中身は入力内容なので，ログには行の数だけを出す
    public var description: String { "CorrectionLedger(records: \(records.count))" }
    public var debugDescription: String { description }
}

// ファイルの形: 1 行目は形式の名前とバージョン，2 行目からは 1 行が 1 つの直しで，欄をタブで区切る．
// 欄の中のタブ，改行，バックスラッシュは \t，\n，\r，\\ と書く．
// バージョン 1 は文節を単位に記録していた．読むときに語の単位に直す(次に書くときに今の形になる)
extension CorrectionLedger {
    private static let formatName = "hajime-corrections"
    static let header = "\(formatName)\t2"
    private static let clauseHeader = "\(formatName)\t1"
    /// 直しの行の先頭の欄．ほかの種類の行(あとの版で足す)と見分ける
    private static let correctionKind = "correction"
    private static let fieldCount = 17
    /// 退けた表記を出したものの欄を足す前の数
    private static let fieldCountWithoutProducer = 16
    /// 固有名詞の種類の欄を足す前の数
    private static let fieldCountWithoutName = 15
    private static let clauseFieldCount = 13

    /// ファイルに書く文字列
    public func encoded() -> String {
        var lines = [Self.header]
        for record in records {
            let previous = Self.fields(of: record.previous), next = Self.fields(of: record.next)
            let fields: [String] = [
                Self.correctionKind, record.source.rawValue, record.reading, record.rejected, record.chosen, record.ending,
                previous.mark, previous.text, next.mark, next.text,
                String(record.chosenCount), String(record.revertedCount), String(record.keptCount), String(record.firstDay), String(record.lastDay),
                record.nameKind?.rawValue ?? "", record.rejectedBy?.rawValue ?? "",
            ]
            lines.append(fields.map(Self.escaped).joined(separator: "\t"))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func fields(of neighbor: CorrectionNeighbor) -> (mark: String, text: String) {
        switch neighbor {
        case .edge: ("edge", "")
        case .word(let text): ("word", text)
        case .weak(let text): ("weak", text)
        case .unclear: ("unclear", "")
        }
    }

    private static func neighbor(mark: String?, text: String) -> CorrectionNeighbor? {
        switch mark {
        case "edge" where text.isEmpty: .edge
        case "word" where !text.isEmpty: .word(text)
        case "weak" where !text.isEmpty: .weak(text)
        case "unclear" where text.isEmpty: .unclear
        default: nil
        }
    }

    /// ファイルの文字列から読む．知らないバージョンなら空．欄の数，長さ，制御文字，数の範囲が合わない行は捨てて，残りを読む．
    /// 鍵が前の行と同じ行も捨てる(バージョン 1 では，文節が違っても同じ語になるので，回数をまとめる)．上限を超える行は読まない
    public init(decoding text: String) {
        self.init()
        // 行は LF か CRLF で区切る(欄の中の改行はエスケープしてある)．文字ではなくスカラー値で切る(CR と LF は 1 文字に数えられるため)
        let lines = text.unicodeScalars.split(omittingEmptySubsequences: true) { $0 == "\n" || $0 == "\r" }.map { String($0) }
        let isClauseFormat = lines.first == Self.clauseHeader
        guard isClauseFormat || lines.first == Self.header else { return }
        for line in lines.dropFirst() {
            guard records.count < DefaultSettings.maximumCorrectionRecords else { break }
            let fields = line.unicodeScalars.split(separator: "\t", omittingEmptySubsequences: false).map { Self.unescaped($0) }
            guard let record = isClauseFormat ? Self.clauseRecord(fields) : Self.record(fields), record.isStorable else { continue }
            if let index = records.firstIndex(where: { $0.hasSameKey(as: record) }) {
                if isClauseFormat { merge(record, into: index) }
            } else {
                records.append(record)
            }
        }
    }

    private static func record(_ fields: [String?]) -> CorrectionRecord? {
        guard [fieldCount, fieldCountWithoutProducer, fieldCountWithoutName].contains(fields.count), fields[0] == correctionKind, let source = fields[1].flatMap(CorrectionRecord.Source.init(rawValue:)),
              let reading = fields[2], let rejected = fields[3], let chosen = fields[4], let ending = fields[5],
              let previousText = fields[7], let previous = neighbor(mark: fields[6], text: previousText),
              let nextText = fields[9], let next = neighbor(mark: fields[8], text: nextText) else { return nil }
        let numbers = fields[10..<15].compactMap { $0.flatMap(Int.init) }
        guard numbers.count == 5 else { return nil }
        return CorrectionRecord(source: source, reading: reading, rejected: rejected, chosen: chosen, ending: ending, previous: previous, next: next,
                                nameKind: fields.count >= fieldCountWithoutProducer ? fields[15].flatMap(NameKind.init(rawValue:)) : nil,
                                rejectedBy: fields.count == fieldCount ? fields[16].flatMap(CorrectionRecord.Producer.init(rawValue:)) : nil, chosenCount: numbers[0], revertedCount: numbers[1], keptCount: numbers[2], firstDay: numbers[3], lastDay: numbers[4])
    }

    /// バージョン 1 の行(文節の読み・表記と，前の文節の末尾)を，直した語の記録にする．後ろの文節は残していないので，後ろの手がかりは無しにする
    private static func clauseRecord(_ fields: [String?]) -> CorrectionRecord? {
        guard fields.count == clauseFieldCount, fields[0] == correctionKind, let source = fields[1].flatMap(CorrectionRecord.Source.init(rawValue:)),
              let reading = fields[2], let rejected = fields[3], let chosen = fields[4], let clause = fields[6],
              let chosenCount = fields[7].flatMap(Int.init), let revertedCount = fields[8].flatMap(Int.init),
              let firstDay = fields[9].flatMap(Int.init), let lastDay = fields[10].flatMap(Int.init) else { return nil }
        let before: String
        switch fields[5] {
        case "start" where clause.isEmpty: before = ""
        case "clause" where !clause.isEmpty: before = clause
        default: return nil
        }
        guard let word = CorrectionDiff.word(reading: Array(reading), rejected: rejected, chosen: chosen) else { return nil }
        let ending = chosen.suffix(word.tailLength).first.map(String.init) ?? ""
        return CorrectionRecord(source: source, reading: word.reading, rejected: word.rejected, chosen: word.chosen, ending: ending,
                                previous: CorrectionNeighbor(before: before + chosen.prefix(word.headLength)), next: .unclear,
                                chosenCount: chosenCount, revertedCount: revertedCount, firstDay: firstDay, lastDay: lastDay)
    }

    private static func escaped(_ field: String) -> String {
        var result = ""
        for character in field.unicodeScalars {
            switch character {
            case "\\": result += "\\\\"
            case "\t": result += "\\t"
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            default: result.unicodeScalars.append(character)
            }
        }
        return result
    }

    /// escaped の逆．知らないエスケープや，末尾で終わったバックスラッシュがあれば nil
    private static func unescaped(_ field: Substring.UnicodeScalarView) -> String? {
        var result = String.UnicodeScalarView()
        var escaping = false
        for character in field {
            if escaping {
                switch character {
                case "\\": result.append("\\")
                case "t": result.append("\t")
                case "n": result.append("\n")
                case "r": result.append("\r")
                default: return nil
                }
                escaping = false
            } else if character == "\\" {
                escaping = true
            } else {
                result.append(character)
            }
        }
        return escaping ? nil : String(result)
    }
}
