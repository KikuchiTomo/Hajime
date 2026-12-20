/// 直した変換が同じ種類の書き方に偏っているとき，既存の設定の変更として出す提案(文脈学習の段 3．R-33)．
///
/// 提案だけで，設定は利用者が自分で変える．自動で書き換えない．種類は，すでに設定のある書き方に限る
/// - 送り仮名: 本則(行う)と許容(行なう)のどちらを先に出すか(`okuriganaStyle`)
/// - 数字の幅: 数字を半角にするか全角にするか(`numberWidth`)
///
/// 提案に使うのは，種類と設定の名前だけ．読みと表記は含めない
public enum CorrectionStyleProposal: String, Sendable, Equatable, CaseIterable {
    case okuriganaAllowed
    case okuriganaStandard
    case numberFullwidth
    case numberHalfwidth

    /// 提案を出したかを覚えるときの名前(ファイル名に使う．英数字だけ)
    public var identifier: String { rawValue }

    /// 直しがどちらの書き方へ向かっているか．どの種類でもなければ nil
    public static func kind(of record: CorrectionRecord) -> CorrectionStyleProposal? {
        let rejected = record.displayRejected, chosen = record.displayChosen
        if Okurigana.rewrite(rejected, to: .allowed) == chosen { return .okuriganaAllowed }
        if Okurigana.rewrite(rejected, to: .standard) == chosen { return .okuriganaStandard }
        if rejected.contains(where: \.isASCIIDigit), widened(rejected) == chosen { return .numberFullwidth }
        if chosen.contains(where: \.isASCIIDigit), widened(chosen) == rejected { return .numberHalfwidth }
        return nil
    }

    /// 数字だけを全角にした文字列
    private static func widened(_ text: String) -> String {
        String(text.unicodeScalars.map { scalar in
            (0x30...0x39).contains(scalar.value) ? Character(Unicode.Scalar(scalar.value + 0xFEE0)!) : Character(scalar)
        })
    }

    /// 今の設定とそろえる提案か．すでにその書き方にしているなら，提案しない
    public func isNeeded(okurigana: OkuriganaStyle, numberWidth: CharacterWidth) -> Bool {
        switch self {
        case .okuriganaAllowed: okurigana != .allowed
        case .okuriganaStandard: okurigana != .standard
        case .numberFullwidth: numberWidth != .fullwidth
        case .numberHalfwidth: numberWidth != .halfwidth
        }
    }

    /// 記録から出す提案．違う語 `DefaultSettings.correctionKindWordsToPropose` 個が，違う場面でそろった(段 2)同じ向きの直しで，
    /// 逆向きの直しが 1 つも無く，今の設定がまだその書き方でないときだけ．複数あれば，この列挙の順で先のもの
    public static func make(from ledger: CorrectionLedger, okurigana: OkuriganaStyle, numberWidth: CharacterWidth,
                            isDismissed: (CorrectionStyleProposal) -> Bool = { _ in false }) -> CorrectionStyleProposal? {
        let records = ledger.records
        guard !records.isEmpty else { return nil }
        var settled: [CorrectionStyleProposal: Int] = [:]
        var seen: [CorrectionRecord] = []
        for record in records {
            guard let kind = kind(of: record) else { continue }
            // 同じ語は 1 つと数える．違う場面でそろっていない語(1 つの場面だけ)は数えない
            if seen.contains(where: { $0.hasSameWord(as: record) }) { continue }
            seen.append(record)
            if CorrectionRecord.agree(records.filter { $0.hasSameWord(as: record) }) { settled[kind, default: 0] += 1 }
        }
        let reverse: [CorrectionStyleProposal: CorrectionStyleProposal] = [.okuriganaAllowed: .okuriganaStandard, .okuriganaStandard: .okuriganaAllowed,
                                                                           .numberFullwidth: .numberHalfwidth, .numberHalfwidth: .numberFullwidth]
        return allCases.first { kind in
            (settled[kind] ?? 0) >= DefaultSettings.correctionKindWordsToPropose
                && records.allSatisfy { Self.kind(of: $0) != reverse[kind] }
                && kind.isNeeded(okurigana: okurigana, numberWidth: numberWidth) && !isDismissed(kind)
        }
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
