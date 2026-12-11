/// 利用者が直した変換ひとつ(文脈学習．R-33)．変換で最初に出た表記を，別の表記に選び直して確定した記録．
///
/// 残すのは，文節の読み，退けた表記，選んだ表記，入力中の前の文節の末尾，回数，日の番号，点数の差，段だけ．
/// 確定した文そのもの，アプリから受け取った前後の文字，アプリの識別子，時刻は残さない
public struct CorrectionRecord: Sendable, Equatable {
    /// 直しのきっかけ
    public enum Source: String, Sendable, Equatable {
        /// 変換で第 1 候補でない表記を選んで確定した
        case reselected
        /// 確定を取り消して，別の表記で確定し直した
        case afterUndo
        /// 読み直しの候補の表示から入れ替えた
        case rereading
    }

    /// 直した文節の前にあったもの
    public enum Previous: Sendable, Equatable {
        /// 入力の先頭(前の文節が無い)
        case sentenceStart
        /// 入力中の前の文節の表記の末尾(DefaultSettings.correctionPreviousClauseLength 字まで)
        case clause(String)
    }

    public var source: Source
    /// 文節の読み(かな)
    public var reading: String
    /// 最初に出ていた表記
    public var rejected: String
    /// 選び直した表記
    public var chosen: String
    public var previous: Previous
    /// 選んだ回数
    public var chosenCount: Int
    /// 自動で出した表記を戻された回数
    public var revertedCount: Int
    /// 最初に選んだ日と最後に選んだ日(1970-01-01 からの日数)．時刻は持たない
    public var firstDay: Int
    public var lastDay: Int
    /// 直したときの，選んだ表記と退けた表記の点数の差(言語モデルの対数確率)．求めていなければ nil
    public var margin: Double?
    /// 効く範囲の段．1 は同じ読みと同じ前の文節，2 はその語のすべての場面
    public var stage: Int

    public init(source: Source, reading: String, rejected: String, chosen: String, previous: Previous, chosenCount: Int = 1, revertedCount: Int = 0,
                firstDay: Int = 0, lastDay: Int = 0, margin: Double? = nil, stage: Int = CorrectionRecord.contextStage) {
        self.source = source
        self.reading = reading
        self.rejected = rejected
        self.chosen = chosen
        self.previous = previous
        self.chosenCount = chosenCount
        self.revertedCount = revertedCount
        self.firstDay = firstDay
        self.lastDay = lastDay
        self.margin = margin
        self.stage = stage
    }

    /// 同じ読みと同じ前の文節でだけ効く段
    public static let contextStage = 1
    /// その語のすべての場面で効く段
    public static let wordStage = 2

    /// 同じ直しかを決める鍵(読み，退けた表記，選んだ表記，前の文節)
    public func hasSameKey(as other: CorrectionRecord) -> Bool {
        reading == other.reading && rejected == other.rejected && chosen == other.chosen && previous == other.previous
    }

    /// 前の文節を決まった長さの末尾に切り，残してよい中身かを確かめたもの．残せなければ nil．
    /// 残せないのは，読みか表記が空か長すぎる，退けた表記と選んだ表記が同じ，制御文字を含む，数が範囲の外，のとき
    public var normalized: CorrectionRecord? {
        var record = self
        if case .clause(let text) = previous {
            let tail = String(text.suffix(DefaultSettings.correctionPreviousClauseLength))
            record.previous = tail.isEmpty ? .sentenceStart : .clause(tail)
            guard Self.isStorable(tail, allowsEmpty: true) else { return nil }
        }
        guard Self.isStorable(reading), Self.isStorable(rejected), Self.isStorable(chosen), rejected != chosen else { return nil }
        guard chosenCount >= 1, revertedCount >= 0, firstDay >= 0, lastDay >= firstDay else { return nil }
        guard stage == Self.contextStage || stage == Self.wordStage, margin?.isFinite ?? true else { return nil }
        return record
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
    // 読みと表記は入力内容そのものなので，ログには段と回数だけを出す
    public var description: String { "CorrectionRecord(stage: \(stage), chosenCount: \(chosenCount), revertedCount: \(revertedCount))" }
    public var debugDescription: String { description }
}

/// 直した変換の記録の表(文脈学習．R-33)．1 行が 1 つの直しで，行の数に上限がある．
/// 値の計算だけを持ち，ファイルの読み書きは CorrectionLedgerStoring の実装が行う
public struct CorrectionLedger: Sendable, Equatable {
    /// record で変えた内容．undo に渡すと元に戻る
    public struct Change: Sendable, Equatable {
        /// 変える前の行．新しく足したときは nil
        fileprivate var before: CorrectionRecord?
        /// 変えたあとの行
        fileprivate var after: CorrectionRecord
        /// 上限を超えて捨てた行
        fileprivate var evicted: [CorrectionRecord]
    }

    public private(set) var records: [CorrectionRecord]

    public init() {
        records = []
    }

    public var isEmpty: Bool { records.isEmpty }

    /// 直しを 1 つ記録する．同じ鍵(読み，退けた表記，選んだ表記，前の文節)の行があれば，回数を足して最後の日を day にする．
    /// 無ければ行を足す．上限を超えたら，最後の日が古く，回数の少ない行から捨てる．
    /// 残せない中身(CorrectionRecord.normalized が nil)なら何もせず nil を返す
    /// - Returns: undo に渡すと元に戻せる値
    @discardableResult
    public mutating func record(_ correction: CorrectionRecord, day: Int) -> Change? {
        var dated = correction
        dated.firstDay = day
        dated.lastDay = day
        guard let added = dated.normalized else { return nil }
        if let index = records.firstIndex(where: { $0.hasSameKey(as: added) }) {
            let before = records[index]
            records[index].chosenCount = before.chosenCount.addingReportingOverflow(added.chosenCount).overflow ? Int.max : before.chosenCount + added.chosenCount
            records[index].lastDay = max(before.lastDay, day)
            records[index].source = added.source
            if let margin = added.margin { records[index].margin = margin }
            return Change(before: before, after: records[index], evicted: [])
        }
        records.append(added)
        return Change(before: nil, after: added, evicted: evict())
    }

    /// record で変えた内容を元に戻す．そのあとで同じ行がさらに変わっていたら，その行は戻さない
    public mutating func undo(_ change: Change) {
        guard let index = records.firstIndex(of: change.after) else { return }
        if let before = change.before {
            records[index] = before
        } else {
            records.remove(at: index)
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

    /// 読みと，最初に出た表記が同じ行
    public func records(reading: String, rejected: String) -> [CorrectionRecord] {
        records.filter { $0.reading == reading && $0.rejected == rejected }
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
// 欄の中のタブ，改行，バックスラッシュは \t，\n，\r，\\ と書く
extension CorrectionLedger {
    static let header = "hajime-corrections\t1"
    /// 直しの行の先頭の欄．ほかの種類の行(あとの版で足す)と見分ける
    private static let correctionKind = "correction"
    private static let sentenceStartMark = "start"
    private static let clauseMark = "clause"
    private static let fieldCount = 13

    /// ファイルに書く文字列
    public func encoded() -> String {
        var lines = [Self.header]
        for record in records {
            let previous: (String, String) = switch record.previous {
            case .sentenceStart: (Self.sentenceStartMark, "")
            case .clause(let text): (Self.clauseMark, text)
            }
            let fields: [String] = [
                Self.correctionKind, record.source.rawValue, record.reading, record.rejected, record.chosen, previous.0, previous.1,
                String(record.chosenCount), String(record.revertedCount), String(record.firstDay), String(record.lastDay),
                record.margin.map { String($0) } ?? "", String(record.stage),
            ]
            lines.append(fields.map(Self.escaped).joined(separator: "\t"))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// ファイルの文字列から読む．形式のバージョンが違えば空．欄の数，長さ，制御文字，数の範囲が合わない行と，
    /// 鍵が前の行と同じ行は捨てて，残りを読む．上限を超える行は読まない
    public init(decoding text: String) {
        self.init()
        // 行は LF か CRLF で区切る(欄の中の改行はエスケープしてある)．文字ではなくスカラー値で切る(CR と LF は 1 文字に数えられるため)
        let lines = text.unicodeScalars.split(omittingEmptySubsequences: true) { $0 == "\n" || $0 == "\r" }.map { String($0) }
        guard lines.first == Self.header else { return }
        for line in lines.dropFirst() {
            guard records.count < DefaultSettings.maximumCorrectionRecords else { break }
            let fields = line.unicodeScalars.split(separator: "\t", omittingEmptySubsequences: false).map { Self.unescaped($0) }
            guard fields.count == Self.fieldCount, fields[0] == Self.correctionKind, let source = fields[1].flatMap(CorrectionRecord.Source.init(rawValue:)),
                let reading = fields[2], let rejected = fields[3], let chosen = fields[4], let clause = fields[6],
                let chosenCount = fields[7].flatMap(Int.init), let revertedCount = fields[8].flatMap(Int.init),
                let firstDay = fields[9].flatMap(Int.init), let lastDay = fields[10].flatMap(Int.init), let marginText = fields[11],
                let stage = fields[12].flatMap(Int.init)
            else { continue }
            let previous: CorrectionRecord.Previous
            switch fields[5] {
            case Self.sentenceStartMark where clause.isEmpty: previous = .sentenceStart
            case Self.clauseMark where !clause.isEmpty && clause.count <= DefaultSettings.correctionPreviousClauseLength: previous = .clause(clause)
            default: continue
            }
            let margin = Double(marginText)
            guard marginText.isEmpty || margin != nil else { continue }
            let record = CorrectionRecord(source: source, reading: reading, rejected: rejected, chosen: chosen, previous: previous, chosenCount: chosenCount,
                                          revertedCount: revertedCount, firstDay: firstDay, lastDay: lastDay, margin: margin, stage: stage)
            guard let valid = record.normalized, valid == record, !records.contains(where: { $0.hasSameKey(as: valid) }) else { continue }
            records.append(valid)
        }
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
