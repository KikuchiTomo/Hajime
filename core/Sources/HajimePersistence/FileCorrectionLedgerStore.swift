import Foundation
import HajimeApplication
import HajimeDomain

/// 直した変換の記録(文脈学習．R-33)を，学習データと同じフォルダの TSV のファイルに保存する．
/// ファイルは本人だけが読み書きでき，端末の外には出さない(同期のフォルダにも置かない)．
/// 追記はせず，変わったときだけ全体を書き直す(消した行をファイルに残さないため)．
/// 設定の「学習」が無効なら読まず，読むだけなら書かない．中身はログに出さない
@MainActor
public final class FileCorrectionLedgerStore: CorrectionLedgerStoring {
    private let fileURL: URL
    /// 読むか・書くかは，使うたびに設定の「学習」(learning)で決める
    private let settings: any SettingsReading
    /// 読んだ記録．まだ読んでいなければ nil
    private var loaded: CorrectionLedger?
    private var hasUnsavedChanges = false
    /// 消した行があり，まだファイルから消せていないか．学習の設定によらず，書けるまで試す
    private var hasUnsavedRemoval = false
    private let reader: StoredFile.Reader

    public convenience init(fileURL: URL, settings: any SettingsReading) {
        self.init(fileURL: fileURL, settings: settings, reader: { try ProtectedFile.read(from: $0, maximumBytes: $1) })
    }

    init(fileURL: URL, settings: any SettingsReading, reader: @escaping StoredFile.Reader) {
        self.fileURL = fileURL
        self.settings = settings
        self.reader = reader
    }

    public var ledger: CorrectionLedger {
        guard settings.current.effectiveLearning != .disabled else { return CorrectionLedger() }
        return load() ?? CorrectionLedger()
    }

    public func update(_ change: (inout CorrectionLedger) -> Void) {
        guard settings.current.effectiveLearning == .enabled else { return }
        // 今はファイルを開けなければ，この 1 件は残さない(空の記録に足して書くと，前の記録をすべて消してしまう)
        guard var changed = load() else { return }
        change(&changed)
        guard changed != loaded else { return }
        loaded = changed
        hasUnsavedChanges = true
    }

    public func flush() {
        guard hasUnsavedRemoval || (hasUnsavedChanges && settings.current.effectiveLearning == .enabled), let loaded else { return }
        guard save(loaded) else { return }
        hasUnsavedChanges = false
        hasUnsavedRemoval = false
    }

    /// 案内を出したことの印のファイル(記録のファイルと同じフォルダ)
    private var noticeURL: URL { fileURL.deletingLastPathComponent().appendingPathComponent(DefaultSettings.learningNoticeFileName) }
    private var noticeMarked = false

    public var learningNoticeShown: Bool {
        // 印があるのを見つけたら覚える(出したあとは，変換のたびにファイルを調べない)
        if !noticeMarked, FileManager.default.fileExists(atPath: noticeURL.path) { noticeMarked = true }
        return noticeMarked
    }

    public func markLearningNoticeShown() {
        guard !learningNoticeShown else { return }
        // 書けなければ，この起動のあいだだけ覚える(次の起動でもう一度出る．エラーの中身にはパスが入るので出さない)
        noticeMarked = true
        try? ProtectedFile.write(Data(), to: noticeURL)
    }

    private var shownProposals: Set<CorrectionStyleProposal> = []

    private func proposalURL(_ proposal: CorrectionStyleProposal) -> URL {
        fileURL.deletingLastPathComponent().appendingPathComponent(DefaultSettings.learningProposalFilePrefix + proposal.identifier)
    }

    public func proposalShown(_ proposal: CorrectionStyleProposal) -> Bool {
        if !shownProposals.contains(proposal), FileManager.default.fileExists(atPath: proposalURL(proposal).path) { shownProposals.insert(proposal) }
        return shownProposals.contains(proposal)
    }

    public func markProposalShown(_ proposal: CorrectionStyleProposal) {
        guard !proposalShown(proposal) else { return }
        // 書けなければ，この起動のあいだだけ覚える(次の起動でもう一度出る)
        shownProposals.insert(proposal)
        try? ProtectedFile.write(Data(), to: proposalURL(proposal))
    }

    /// ファイルに書く．書けなければ false(次に書き出すときにもう一度試す．エラーの中身にはパスが入るので出さない)
    private func save(_ ledger: CorrectionLedger) -> Bool {
        do {
            if ledger.isEmpty {
                // 行が無くなったらファイルごと消す
                if FileManager.default.fileExists(atPath: fileURL.path) { try FileManager.default.removeItem(at: fileURL) }
            } else {
                try ProtectedFile.write(Data(ledger.encoded().utf8), to: fileURL)
            }
            return true
        } catch {
            return false
        }
    }

    public func removeAll() {
        loaded = CorrectionLedger()
        hasUnsavedRemoval = true
        flush()
    }

    public func remove(where matches: (CorrectionRecord) -> Bool) {
        guard var changed = load() else { return }
        guard changed.remove(where: matches) > 0 else { return }
        loaded = changed
        hasUnsavedRemoval = true
        flush()
    }

    /// 記録を読む．読めないファイル(無い・大きすぎる・UTF-8 でない)は空の記録として始める．合わない行は CorrectionLedger が捨てる．
    /// 今は開けないファイルなら nil を返し，次に使うときに読み直す
    private func load() -> CorrectionLedger? {
        if let loaded { return loaded }
        let ledger: CorrectionLedger
        switch StoredFile.read(fileURL, maximumBytes: DefaultSettings.maximumCorrectionLedgerFileBytes, using: reader) {
        case .unavailable: return nil
        case .missing, .invalid: ledger = CorrectionLedger()
        case .data(let data): ledger = String(data: data, encoding: .utf8).map(CorrectionLedger.init(decoding:)) ?? CorrectionLedger()
        }
        loaded = ledger
        return ledger
    }
}
