import HajimeDomain

/// 確定した分岐図から，利用者が直した文節を直した変換の記録(CorrectionLedger．文脈学習．R-33)に書く．
///
/// 書くのは，最初に出た表記(文節の 1 段目)と違う表記を選んで確定した文節だけ．選び直さなかった文節は書かない．
/// 設定の「学習」が有効でなければ書かない(CorrectionLedgerStoring.update が確かめる)．
/// 読みと表記はログに出さない
@MainActor
final class CorrectionRecorder {
    private let store: any CorrectionLedgerStoring
    private let calendar: any CalendarReading
    /// 最後の確定で書いた内容．確定の取り消しと，最後の学習の取り消しで戻す
    private var lastChanges: [CorrectionLedger.Change] = []

    init(store: any CorrectionLedgerStoring, calendar: any CalendarReading) {
        self.store = store
        self.calendar = calendar
    }

    /// 確定を始める．前の確定で書いた内容は，もう取り消しの対象にしない
    func beginCommit() {
        lastChanges = []
    }

    /// 確定する分岐図の，直した文節を記録する
    /// - Parameters:
    ///   - reading: 分岐図の読み全体
    ///   - afterUndo: 確定を取り消したあとの確定し直しか
    ///   - swapped: 読み直しのチップで入れ替えた文節の，読みの中の位置
    func record(_ lattice: SegmentLattice, reading: String, afterUndo: Bool, swapped: Set<Int> = []) {
        let corrections = Self.corrections(in: lattice, reading: reading, source: afterUndo ? .afterUndo : .reselected, swapped: swapped)
        guard !corrections.isEmpty else { return }
        let day = calendar.now().dayNumber
        store.update { ledger in
            lastChanges = corrections.compactMap { ledger.record($0, day: day) }
        }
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

    /// 読みに対してその表記を選んだ行を消す(「候補を学習から削除」)．消した行があれば true
    @discardableResult
    func forget(reading: String, chosen: String) -> Bool {
        var removed = 0
        store.update { ledger in
            removed = ledger.remove { $0.reading == reading && $0.chosen == chosen }
        }
        return removed > 0
    }

    /// 分岐図の中の，最初に出た表記と違う表記を選んだ文節．
    /// 日付や記号，絵文字，連想の語，コマンドを選んだ文節は除く(表記の選び直しではないため)
    static func corrections(in lattice: SegmentLattice, reading: String, source: CorrectionRecord.Source, swapped: Set<Int> = []) -> [CorrectionRecord] {
        var result: [CorrectionRecord] = []
        for (index, segment) in lattice.segments.enumerated() {
            guard !segment.isPending, let first = segment.candidates.first else { continue }
            let selected = segment.selected
            guard selected.text != first.text, isNotation(selected), isNotation(first) else { continue }
            let previous: CorrectionRecord.Previous = index == 0 ? .sentenceStart : .clause(lattice.segments[index - 1].selected.text)
            result.append(CorrectionRecord(source: swapped.contains(segment.readingStart) ? .card : source, reading: String(reading.dropFirst(segment.readingStart).prefix(segment.readingLength)),
                                           rejected: first.text, chosen: selected.text, previous: previous))
        }
        return result
    }

    /// 読みの表記のひとつか(その読みをいつ変換しても同じ字になる候補か)
    private static func isNotation(_ candidate: Candidate) -> Bool {
        switch candidate.origin {
        // 打ち間違いを直した読みの候補(.correction)は，別の読みの表記．覚えると，次から打ったとおりの読みに別の読みの字が先に出る
        case .symbol, .emoji, .association, .command, .correction: false
        case .engine, .asTyped, .romajiReading, .variant, .sentencePart, .combined, .userDictionary: true
        }
    }
}
