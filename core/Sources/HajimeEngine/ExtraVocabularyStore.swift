import Foundation
import HajimeApplication
import HajimeDomain

/// 追加の語彙(ExtraVocabularyRelease)を，利用者が選んだファイルから入れ，起動のときに使う場所を返す．通信はしない．
///
/// 変換のエンジンは辞書のファイルを使うたびに開くので，動いているあいだは使っている辞書を書き換えも消しもしない．
/// 入れるときは版ごとの別の場所に置き，消すときは印だけを置く．どちらも次に起動したときから効く．
/// 学習・ユーザー辞書・設定には触らない
public struct ExtraVocabularyStore: Sendable {
    /// 配布物を directory に展開する．できなければ投げる
    public typealias Extractor = @Sendable (_ archive: URL, _ directory: URL) throws -> Void

    private static let removalMark = "removed"
    private static let stagingPrefix = "staging-"

    public let root: URL
    public let release: ExtraVocabularyRelease
    private let extract: Extractor
    private let records: (any VerificationRecordStoring)?
    private let appVersion: String

    /// - Parameters:
    ///   - root: 置き場所(この端末の利用者だけの場所)．無ければ入れるときに作る
    ///   - records: 確かめた結果の記録(ADR 0017)．appVersion と一緒に StartupResources.verified と同じものを渡すと，入れるときに確かめた結果を書き，次の起動で確かめ直さない
    public init(root: URL, release: ExtraVocabularyRelease = DefaultSettings.converterExtraVocabularyRelease, records: (any VerificationRecordStoring)? = nil,
                appVersion: String = "", extract: @escaping Extractor = ArchiveTool.extract) {
        self.root = root
        self.release = release
        self.records = records
        self.appVersion = appVersion
        self.extract = extract
    }

    private var home: URL { root.appendingPathComponent(release.identifier, isDirectory: true) }
    private var mark: URL { root.appendingPathComponent(Self.removalMark, isDirectory: false) }
    /// 変換のエンジンに渡す辞書のディレクトリ
    public var dictionaryDirectory: URL { home.appendingPathComponent(BundledDictionary.directoryName, isDirectory: true) }

    /// 入れてあるか(中身は確かめない)．消す印があれば，入れていないものとして扱う
    public var isInstalled: Bool {
        FileManager.default.fileExists(atPath: dictionaryDirectory.appendingPathComponent(BundledDictionary.manifestName).path) && !isMarkedForRemoval
    }

    private var isMarkedForRemoval: Bool { FileManager.default.fileExists(atPath: mark.path) }

    /// 起動のときに確かめる辞書の場所．入れていなければ nil
    public func startupDirectory() -> URL? { isInstalled ? dictionaryDirectory : nil }

    /// 使わない版・消す印のあるもの・途中で止まった展開を消す．辞書を開く前に呼ぶ(開いているものを消さないため)
    public func discardUnused() {
        let manager = FileManager.default
        guard let names = try? manager.contentsOfDirectory(atPath: root.path) else { return }
        let removing = isMarkedForRemoval
        for name in names where name != Self.removalMark && (removing || name != release.identifier) {
            try? manager.removeItem(at: root.appendingPathComponent(name))
        }
        // 消し終えてから印を外す．途中で止まっても，次の起動で続きを消す
        if removing, (try? manager.contentsOfDirectory(atPath: root.path)) == [Self.removalMark] { try? manager.removeItem(at: mark) }
    }

    /// 配布物のファイルを確かめ，展開し，中身を確かめてから入れる．どこかで合わなければ，前の状態のまま何も残さない．
    /// 数十秒かかるので，メインスレッドの外で呼ぶ
    public func install(from archive: URL) throws(SettingsFileFailure) {
        let manager = FileManager.default
        guard let (_, size) = FileDigest.openRegularFile(at: archive) else { throw .notFound }
        // 大きさが違うファイルは，写す前に断る
        guard size == release.archiveBytes else { throw .notVocabulary }
        let staging = root.appendingPathComponent(Self.stagingPrefix + UUID().uuidString, isDirectory: true)
        defer { try? manager.removeItem(at: staging) }
        do {
            try manager.createDirectory(at: staging, withIntermediateDirectories: true)
            // 確かめてから展開するまでのあいだに差し替えられないよう，自分の場所に写したものを確かめて展開する
            let copy = staging.appendingPathComponent("archive.tar.gz", isDirectory: false)
            try manager.copyItem(at: archive, to: copy)
            guard let (handle, _) = FileDigest.openRegularFile(at: copy),
                  (try? FileDigest.sha256(of: handle, maximumBytes: release.archiveBytes)) == release.archiveSHA256 else { throw SettingsFileFailure.notVocabulary }
            try extract(copy, staging)
            let extracted = staging.appendingPathComponent(release.directoryName, isDirectory: true)
            guard let found = try? BundledDictionary.verified(at: extracted.appendingPathComponent(BundledDictionary.directoryName, isDirectory: true),
                                                              expectedManifestSHA256: release.manifestSHA256, previous: nil,
                                                              recording: records != nil) else { throw SettingsFileFailure.notVocabulary }
            // 消す印のある同じ版は，まだ使っているかもしれないので置き換えず，印だけを外す
            if !manager.fileExists(atPath: dictionaryDirectory.path) {
                try? manager.removeItem(at: home)
                try manager.moveItem(at: extracted, to: home)
                record(found.record)
            }
            if isMarkedForRemoval { try manager.removeItem(at: mark) }
        } catch let failure as SettingsFileFailure {
            throw failure
        } catch {
            throw .writeFailed
        }
    }

    /// 展開した場所で確かめた結果を，移した先の記録として書く．移した先のファイルの大きさ・更新日時・ファイル ID が，確かめたときと同じことを見てから書く
    /// (違えば verified がすべてのハッシュを求め直し，合わなければ書かない)．書けなければ，次の起動で確かめ直すだけ
    private func record(_ staged: VerificationRecord.Entry?) {
        guard let records, !appVersion.isEmpty, var moved = staged else { return }
        moved.location = dictionaryDirectory.path
        guard let entry = try? BundledDictionary.verified(at: dictionaryDirectory, expectedManifestSHA256: release.manifestSHA256,
                                                          previous: moved, recording: true).record else { return }
        var record = VerificationRecord(appVersion: appVersion, entries: records.load()?.entries(for: appVersion) ?? [:])
        record.entries[StartupResources.extraVocabularyKey] = entry
        records.save(record)
    }

    /// 次に起動したときに消す印を置く
    public func remove() throws(SettingsFileFailure) {
        guard isInstalled else { return }
        do { try Data().write(to: mark) } catch { throw .writeFailed }
    }
}

/// OS に入っている tar で配布物を展開する
public enum ArchiveTool {
    struct ExtractionFailed: Error {}

    /// Windows は 10(1803)から，macOS と Linux は OS の一部として入っている．PATH は使わず，決まった場所のものだけを動かす
    private static var candidates: [URL] {
        #if os(Windows)
        let root = ProcessInfo.processInfo.environment["SystemRoot"] ?? "C:\\Windows"
        return [URL(fileURLWithPath: root, isDirectory: true).appendingPathComponent("System32\\tar.exe", isDirectory: false)]
        #else
        return ["/usr/bin/tar", "/bin/tar"].map { URL(fileURLWithPath: $0, isDirectory: false) }
        #endif
    }

    @Sendable public static func extract(_ archive: URL, to directory: URL) throws {
        try run(["-xzf", nativePath(archive), "-C", nativePath(directory)])
    }

    /// OS のコマンドに渡すパス．Windows では，区切りがバックスラッシュの形になる
    static func nativePath(_ url: URL) -> String {
        url.withUnsafeFileSystemRepresentation { $0.map { String(cString: $0) } } ?? url.path
    }

    static func run(_ arguments: [String]) throws {
        guard let tool = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else { throw ExtractionFailed() }
        #if os(Windows)
        guard try ChildProcess(tool, arguments: arguments).waitUntilExit() == 0 else { throw ExtractionFailed() }
        #else
        let process = Process()
        process.executableURL = tool
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw ExtractionFailed() }
        #endif
    }
}

/// 設定の画面から頼まれる，追加の語彙の操作
@MainActor
public final class ExtraVocabulary: ExtraVocabularyManaging {
    private let store: ExtraVocabularyStore
    /// 今の変換が追加の語彙を使っているか．起動のときに決まり，動いているあいだは変わらない
    private let isInUse: Bool
    private var wasRejected: Bool
    private let resolve: (String) -> URL?

    /// - Parameters:
    ///   - outcome: 起動のときに確かめた結果(StartupResources.extraVocabulary)
    ///   - resolve: 設定の画面から受け取ったパスを確かめて URL にする．使えないパスなら nil
    public init(store: ExtraVocabularyStore, outcome: StartupResources.ExtraVocabularyOutcome, resolve: @escaping (String) -> URL?) {
        self.store = store
        self.resolve = resolve
        isInUse = outcome == .used
        wasRejected = outcome == .rejected
    }

    public var status: ExtraVocabularyStatus {
        let state: ExtraVocabularyStatus.State = switch (store.isInstalled, isInUse) {
        case (true, true): .inUse
        case (true, false): wasRejected ? .rejected : .startsNextTime
        case (false, true): .endsNextTime
        case (false, false): .notInstalled
        }
        return ExtraVocabularyStatus(state: state, release: store.release)
    }

    public func install(from path: String) async throws(SettingsFileFailure) {
        guard let archive = resolve(path) else { throw .invalidPath }
        let store = store
        // 確かめに落ちた辞書は使っていないので，入れ直す前に消してよい
        if wasRejected { try? FileManager.default.removeItem(at: store.dictionaryDirectory) }
        let result = await Task.detached(priority: .utility) { () -> Result<Void, SettingsFileFailure> in
            Result { () throws(SettingsFileFailure) in try store.install(from: archive) }
        }.value
        try result.get()
        wasRejected = false
    }

    public func remove() throws(SettingsFileFailure) {
        try store.remove()
    }
}
