import HajimeDomain

/// 確定した文から，利用者が直した語を直した変換の記録(CorrectionLedger．文脈学習．R-33)に書く．
///
/// 直した語として書くのは，最初に見せた文と違う表記で確定した所だけ．選び直さなかった所は新しい行にしない
/// (誤変換に気付かずに確定することがあり，自分で出した表記で学習を強めないため)．すでにある行には，次の印を付ける
/// - 記録を使って出した表記をそのまま確定した: 最後に使った日を進める(回数は増やさない)
/// - 記録を使って出した表記を戻した: その場面の行を消し，同じ直しのほかの行に戻された印を付ける
/// - 退けた表記のまま確定した: 同じ読みの表記を使い分けている印を付ける
///
/// 設定の「学習」が有効でなければ書かない(CorrectionLedgerStoring.update が確かめる)．読みと表記はログに出さない
@MainActor
final class CorrectionRecorder {
    private let store: any CorrectionLedgerStoring
    private let calendar: any CalendarReading
    /// 最後の確定で変えた行．確定の取り消しと，最後の学習の取り消しで戻す
    private var lastChanges: [CorrectionLedger.Change] = []
    /// 前の確定で作った索引．記録が変わっていなければ，確定のたびに作り直さない
    private var cachedIndex: (ledger: CorrectionLedger, index: CorrectionIndex)?

    init(store: any CorrectionLedgerStoring, calendar: any CalendarReading) {
        self.store = store
        self.calendar = calendar
    }

    /// 確定を始める．前の確定で書いた内容は，もう取り消しの対象にしない
    func beginCommit() {
        lastChanges = []
    }

    /// 確定した文を最初に見せた文と比べて記録する
    /// - Parameters:
    ///   - shown: 最初に見せた文
    ///   - committed: 確定した文
    ///   - reading: 読み全体
    ///   - usesRecords: 変換に記録を使っているか(設定の「文脈学習」)
    ///   - leading: 入力の前にある文字．場面を比べるのに使うだけで，記録には残さない
    ///   - typedBefore: leading の末尾のうち，同じ利用者が打って確定した文字．前の語として記録に残してよい
    ///   - afterUndo: 確定を取り消したあとの確定し直しか
    ///   - cards: 読み直しのチップで入れ替えた文節の，読みの中の範囲
    ///   - range: 確定した読みの範囲．文の先頭の文節だけを確定したときに渡す(残りの文節は，残りを確定したときに記録する)．nil なら全体
    func record(shown: [AlignedConversion.Piece], committed: [AlignedConversion.Piece], reading: String, usesRecords: Bool, leading: String, typedBefore: String,
                afterUndo: Bool, cards: [Range<Int>] = [], in range: Range<Int>? = nil,
                rejectedBy: (CorrectionDiff.Change) -> CorrectionRecord.Producer? = { _ in nil },
                unrefined: (shown: [AlignedConversion.Piece], committed: [AlignedConversion.Piece])? = nil) {
        var found = CorrectionDiff.changes(from: shown, to: committed, reading: reading, typedBefore: typedBefore)
        // 語に切り直す前の比べ方で取れる直しも残す(切り直す前の文節の形のまま，次に同じ文が出たときに当てるため)
        if let unrefined {
            for change in CorrectionDiff.changes(from: unrefined.shown, to: unrefined.committed, reading: reading, typedBefore: typedBefore)
            where !found.contains(where: { $0.reading == change.reading && $0.rejected == change.rejected && $0.chosen == change.chosen }) {
                found.append(change)
            }
        }
        let changes = found
            .filter { change in range.map { $0.lowerBound <= change.range.lowerBound && change.range.upperBound <= $0.upperBound } ?? true }
        let ledger = store.ledger
        guard !changes.isEmpty || !ledger.isEmpty, let sentence = AlignedConversion(pieces: committed, reading: reading) else { return }
        let day = calendar.now().dayNumber
        // 一部だけを確定したときは，残りがまだ変わりうるので，使い分けの印は残りを確定したときに付ける
        var kept = range == nil ? index(for: ledger).kept(in: sentence) : []
        store.update { ledger in
            for change in changes {
                let record = CorrectionRecord(change, source: cards.contains { $0.overlaps(change.range) } ? .card : afterUndo ? .afterUndo : .reselected,
                                              rejectedBy: rejectedBy(change))
                // 退けた表記を選んでいた行．同じ場面の行は，その行が出した表記を退けたので消す．ほかの場面の行には戻された印を付ける
                let producers = ledger.records.filter { $0.original(producing: record) != nil }
                let applied = usesRecords ? producers.filter { row in
                    // 送りがなを除いた形と，前の版が送りがなを除いて書いた行は，その読みの範囲の場面で比べる
                    [row, row.stem].compactMap { $0 }.contains { form in
                        let start = change.range.lowerBound, end = min(start + form.reading.count, change.range.upperBound)
                        return form.applies(in: CorrectionScene(in: sentence, range: start..<end, leading: leading, okurigana: form.okurigana))
                    }
                } : []
                for row in producers {
                    var marked = row
                    marked.revertedCount += 1
                    apply(ledger.change(row, to: applied.contains(row) ? nil : marked))
                }
                kept.removeAll { row in producers.contains(row) }
                if usesRecords {
                    // 同じ場面で別の表記を選んでいた行は，今の選び直しと食い違うので消す(残すと，どちらが先に出るかが決まらない)
                    for row in ledger.records where row.conflicts(with: record, in: {
                        CorrectionScene(in: sentence, range: change.range, leading: leading, okurigana: $0)
                    }) { apply(ledger.change(row, to: nil)) }
                }
                if let original = applied.max(by: { $0.lastDay < $1.lastDay })?.original(producing: record) {
                    // 記録を使う前の表記からの直しとして書く．その表記に戻したのなら，行を消すだけで元に戻るので書かない
                    var fresh = record
                    fresh.rejected = original
                    if original != record.chosen { apply(ledger.record(fresh, day: day)) }
                } else {
                    apply(ledger.record(record, day: day))
                }
            }
            for row in kept {
                var marked = row
                marked.keptCount += 1
                apply(ledger.change(row, to: marked))
            }
            if usesRecords, range == nil {
                // 使い続けている行を，上限で捨てないようにする
                for row in ledger.records where row.lastDay < day && row.isUsed(in: sentence, leading: leading) {
                    var used = row
                    used.lastDay = day
                    apply(ledger.change(row, to: used))
                }
            }
        }
    }

    /// 記録の索引．記録が前と同じなら，作ってあるものを使う
    private func index(for ledger: CorrectionLedger) -> CorrectionIndex {
        if let cachedIndex, cachedIndex.ledger == ledger { return cachedIndex.index }
        let index = CorrectionIndex(ledger)
        cachedIndex = (ledger, index)
        return index
    }

    /// 文の range に，記録を使って出した表記があるか(候補のウィンドウの印に使う)
    func recalls(in range: Range<Int>, of pieces: [AlignedConversion.Piece], reading: String, leading: String) -> Bool {
        let ledger = store.ledger
        guard !ledger.isEmpty, let sentence = AlignedConversion(pieces: pieces, reading: reading) else { return false }
        return ledger.records.contains { $0.isUsed(in: sentence, leading: leading, within: range) }
    }

    /// 文の range に記録を使って出した表記があるとき，その直しの回数と，最後に使った日からの日数(候補の横の理由に使う．数だけで，読みと表記は返さない)．
    /// 当たった行が複数なら，回数は最も多い行，日数は最も新しい行
    func recallNote(in range: Range<Int>, of pieces: [AlignedConversion.Piece], reading: String, leading: String) -> (count: Int, daysAgo: Int)? {
        let ledger = store.ledger
        guard !ledger.isEmpty, let sentence = AlignedConversion(pieces: pieces, reading: reading) else { return nil }
        let used = ledger.records.filter { $0.isUsed(in: sentence, leading: leading, within: range) }
        guard let count = used.map(\.chosenCount).max(), let last = used.map(\.lastDay).max() else { return nil }
        return (count, max(calendar.now().dayNumber - last, 0))
    }

    /// 最後の確定で記録を変えたか
    var madeChanges: Bool { !lastChanges.isEmpty }

    /// 設定の変更の提案(段 3)．違う語 3 つが違う場面でそろった同じ種類の直しがあり，まだ提案していないときだけ返す
    func styleProposal(okurigana: OkuriganaStyle, numberWidth: CharacterWidth) -> CorrectionStyleProposal? {
        CorrectionStyleProposal.make(from: store.ledger, okurigana: okurigana, numberWidth: numberWidth) { store.proposalShown($0) }
    }

    func markProposalShown(_ proposal: CorrectionStyleProposal) { store.markProposalShown(proposal) }

    /// 文脈学習が初めて効いた案内を，まだ出していないか
    var needsLearningNotice: Bool { !store.learningNoticeShown }

    func markLearningNoticeShown() { store.markLearningNoticeShown() }

    /// 文の range にある直した表記の直しが，すべて違う場面でそろっているか．直した表記が無ければ false．
    /// 確定した文を record で書いたあとに聞く
    func isSettled(in range: Range<Int>, of pieces: [AlignedConversion.Piece], reading: String) -> Bool {
        let records = store.ledger.records
        guard !records.isEmpty, let sentence = AlignedConversion(pieces: pieces, reading: reading) else { return false }
        let rows = records.filter { sentence.contains(text: $0.chosen, reading: $0.reading, within: range) }
        return !rows.isEmpty && rows.allSatisfy { row in CorrectionRecord.agree(records.filter { $0.hasSameWord(as: row) }) }
    }

    private func apply(_ change: CorrectionLedger.Change?) {
        if let change { lastChanges.append(change) }
    }

    /// 最後の確定で書いた内容を戻す．戻したものがあれば true
    @discardableResult
    func undoLastCommit() -> Bool {
        guard !lastChanges.isEmpty else { return false }
        let changes = lastChanges
        lastChanges = []
        store.update { ledger in
            for change in changes.reversed() { ledger.undo(change) }
        }
        return true
    }

    /// 文節の読みでその表記を選んだ行を消す(「候補を学習から削除」)．消した行があれば true
    /// - Parameter clause: 選んでいる文節
    @discardableResult
    func forget(_ clause: AlignedConversion.Piece, reading: String) -> Bool {
        guard let sentence = AlignedConversion(pieces: [clause], reading: reading) else { return false }
        var removed = 0
        store.update { ledger in
            removed = ledger.remove { sentence.contains(text: $0.chosen, reading: $0.reading) }
        }
        return removed > 0
    }
}
