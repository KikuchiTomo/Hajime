import HajimeDomain

/// 学習した内容の一覧と，1 つずつの削除(設定の画面)．変換器が学習した語句と，選び直した変換の記録(文脈学習)をまとめて扱う
@MainActor
public final class LearnedContents {
    private let phrases: any LearnedPhraseStoring
    private let corrections: any CorrectionLedgerStoring

    public init(phrases: any LearnedPhraseStoring, corrections: any CorrectionLedgerStoring) {
        self.phrases = phrases
        self.corrections = corrections
    }

    /// 一覧．最後に使った日が新しく，回数の多いものから，上限(DefaultSettings.maximumListedLearnedEntries)まで
    public func entries() -> [LearnedEntry] {
        let records = corrections.ledger.records.map {
            LearnedEntry(kind: .correction(rejected: $0.displayRejected), reading: $0.displayReading, text: $0.displayChosen, count: $0.chosenCount, lastDay: $0.lastDay)
        }
        // 直した変換は前後の語ごとに行を持つので，同じ直しは 1 行にまとめて回数を足す
        var merged: [LearnedEntry] = []
        for record in records {
            if let index = merged.firstIndex(where: { $0.isSameItem(as: record) }) {
                merged[index].count += record.count
                merged[index].lastDay = max(merged[index].lastDay, record.lastDay)
            } else {
                merged.append(record)
            }
        }
        let sorted = (phrases.learnedPhrases() + merged).sorted {
            ($1.lastDay, $1.count, $0.reading, $0.text) < ($0.lastDay, $0.count, $1.reading, $1.text)
        }
        return Array(sorted.prefix(DefaultSettings.maximumListedLearnedEntries))
    }

    /// 選んだ行の学習を消す．学習の設定(有効・読むだけ・無効)によらず消す
    public func remove(_ entries: [LearnedEntry]) {
        let learned = entries.filter { $0.kind == .phrase }
        if !learned.isEmpty { phrases.forget(learned) }
        let records = entries.filter { $0.kind != .phrase }
        guard !records.isEmpty else { return }
        corrections.remove { record in
            records.contains { $0.kind == .correction(rejected: record.displayRejected) && $0.reading == record.displayReading && $0.text == record.displayChosen }
        }
    }
}
