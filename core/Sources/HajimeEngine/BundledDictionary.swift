import Foundation
import HajimeDomain

/// アプリに入れるかな漢字変換の辞書のディレクトリ．azooKey の fork を組み込むときは hajime-dictionary(azooKey の辞書に Mozc と Mozc UT 辞書の語を足したもの)，
/// 自作のエンジンだけで組むときは hajime-converter-dictionary(Mozc を土台にした HJCD と索引)．
///
/// 外から取得するファイルなので，辞書に入っているファイルごとの SHA-256 の一覧(SHA256SUMS)の SHA-256 をここに書き，
/// 一覧と，一覧にあるすべてのファイルが一致したものだけを使う(docs/dev/SECURITY-MODEL.md)．
/// 版を変えるときは tools/dictionary/fetch_dictionary.sh・fetch_dictionary.ps1 と一緒に書き換える．
/// 辞書の形は AzooKeyKanaKanjiConverter の版に合わせて作ってあるので，core/Package.swift の fork の revision を上げるときは作り直した版に上げる
public struct BundledDictionary: Sendable, Equatable {
    public enum VerificationError: Error, Equatable {
        /// 一覧が無いか，ふつうのファイルでない
        case manifestNotFound
        /// 一覧の SHA-256 が合わない
        case manifestMismatch
        /// 一覧の行の形が正しくない(ディレクトリの外を指すパスを含む)
        case malformedManifest
        /// 一覧にあるファイルが無いか，ふつうのファイルでない
        case fileNotFound
        /// 一覧にあるファイルが大きさの上限を超えた
        case fileTooLarge
        /// 一覧にあるファイルの SHA-256 が合わない
        case hashMismatch
    }

    #if AzooKey
    /// https://github.com/KikuchiTomo/hajime-dictionary の v0.6.2
    public static let version = "0.6.2"
    public static let expectedManifestSHA256 = "5b0239d76acd750a7326466557dbdbf68f7e236172fb00fff1e04049ece56ce1"
    /// azooKey のエンジンが辞書として読むのに要るファイル．一覧にこのどれかが無ければ辞書として使わない．
    /// 本文を 1 つのファイルにまとめた形(DictionaryPackFile)と，まとめる前の形の両方を読む
    static let requiredFiles = [DefaultSettings.dictionaryPackFileName, "louds/charID.chid"]
    #else
    /// 自作のかな漢字変換のエンジンの辞書(hajime-converter-dictionary．Mozc を土台にした HJCD と索引．
    /// https://github.com/KikuchiTomo/Hajime の Releases の models/hajime-converter-dictionary-0.7.0)．
    /// 版を変えるときは tools/dictionary/fetch_converter_dictionary.sh・fetch_converter_dictionary.ps1 と一緒に書き換える
    public static let version = "0.7.0"
    public static let expectedManifestSHA256 = "47220f5df8506bdb9c9ad631b06f473a9fc8ea4a8c18418ce132714099cf9b03"
    /// 自作のエンジンが辞書として読むのに要るファイル
    static let requiredFiles = [DefaultSettings.converterDictionaryFileName]
    #endif
    /// アプリの中で辞書を置くディレクトリの名前
    public static let directoryName = "Dictionary"
    static let manifestName = "SHA256SUMS"

    public let url: URL
    /// 専門用語の辞書(R-29)のファイル．一覧にあって確かめたときだけ持つ(v0.5.0 より前の辞書には無い)
    public let termDictionaryURL: URL?
    /// 予測に使う読みの索引(ReadingIndex)のファイル．一覧にあって確かめたときだけ持つ(v0.6.0 より前の辞書には無い)
    public let readingIndexURL: URL?
    /// 語をその読みで読む割合(ReadingShares)のファイル．一覧にあって確かめたときだけ持つ(v0.6.1 より前の辞書には無い)
    public let readingSharesURL: URL?

    /// 語をその読みで読む割合．ファイルが無いか，形が正しくなければ nil(足さずに変換する)
    public var readingShares: ReadingShares? { readingSharesURL.flatMap(Self.readingShares(at:)) }

    /// 割合のファイルを読む
    public static func readingShares(at url: URL) -> ReadingShares? {
        (try? String(contentsOf: url, encoding: .utf8)).flatMap { try? ReadingShares(text: $0) }
    }
    /// 再変換に使う表記の索引(SurfaceIndex)のファイル．一覧にあって確かめたときだけ持つ(v0.6.1 より前の辞書には無い)
    public let surfaceIndexURL: URL?

    /// ディレクトリに，エンジンが辞書として読むファイルがあるか
    static func isDictionary(at directory: URL) -> Bool {
        requiredFiles.contains { FileManager.default.fileExists(atPath: directory.appendingPathComponent($0, isDirectory: false).path) }
    }

    /// ディレクトリを確かめてから作る．一覧かファイルのどれかが合わなければ使わない
    public static func verified(at directory: URL) throws(VerificationError) -> BundledDictionary {
        try verified(at: directory, expectedManifestSHA256: expectedManifestSHA256)
    }

    /// 確かめる値を渡せる形．テストで小さな辞書を使って確かめるため
    static func verified(at directory: URL, expectedManifestSHA256: String) throws(VerificationError) -> BundledDictionary {
        try verified(at: directory, expectedManifestSHA256: expectedManifestSHA256, previous: nil, recording: false).dictionary
    }

    /// 前回の記録(ADR 0017)と同じファイルなら，ファイルごとのハッシュを求めずに使う(StartupResources)．
    /// recording なら，合ったときにこの辞書の記録を返す
    static func verified(at directory: URL, previous: VerificationRecord.Entry?, recording: Bool)
        throws(VerificationError) -> (dictionary: BundledDictionary, record: VerificationRecord.Entry?) {
        try verified(at: directory, expectedManifestSHA256: expectedManifestSHA256, previous: previous, recording: recording)
    }

    /// 一覧は記録に頼らず毎回読んで確かめる(小さく，記録と比べるファイルの並びを決めるため)．
    /// 一覧にあるすべてのファイルの大きさ・更新日時・ファイル ID が前回の記録と同じなら，ファイルごとのハッシュは求めない
    /// ファイルのハッシュは digest で求める(テストで，どのファイルをどう並べて読んだかを数えるため)
    static func verified(at directory: URL, expectedManifestSHA256: String, previous: VerificationRecord.Entry?, recording: Bool,
                         digest: @Sendable (FileHandle, Int) throws(FileDigest.TooLarge) -> String = FileDigest.sha256(of:maximumBytes:))
        throws(VerificationError) -> (dictionary: BundledDictionary, record: VerificationRecord.Entry?) {
        let manifestURL = directory.appendingPathComponent(manifestName, isDirectory: false)
        guard let (handle, _) = FileDigest.openRegularFile(at: manifestURL) else { throw .manifestNotFound }
        // 一度だけ開いて読み，読んだ中身でハッシュを確かめてから解釈する(確かめてから読み直すあいだに差し替えられないように)
        guard let data = try? FileDigest.read(handle, maximumBytes: DefaultSettings.maximumBundledDictionaryManifestBytes),
            FileDigest.sha256(of: data) == expectedManifestSHA256 else { throw .manifestMismatch }
        guard let text = String(data: data, encoding: .utf8) else { throw .malformedManifest }
        let entries = try parse(text)
        guard entries.contains(where: { requiredFiles.contains($0.path) }) else { throw .malformedManifest }
        let record = recording || previous != nil
            ? self.record(of: entries.map(Entry.init), in: directory, expectedManifestSHA256: expectedManifestSHA256) : nil
        if record == nil || record != previous {
            // ファイルは数千あり，確かめ直すときはすべて読むので，コアの数だけ並べて確かめる．
            // どれか 1 つでも合わなければ使わない．理由は一覧の順で最初に見つかったものにする(並べ方で変わらないように)
            let failures = ConcurrentWork.map(entries.map(Entry.init)) { entry in check(entry, in: directory, digest: digest) }
            if let failure = failures.lazy.compactMap({ $0 }).first { throw failure }
        }
        func listed(_ name: String) -> URL? {
            entries.contains { $0.path == name } ? directory.appendingPathComponent(name, isDirectory: false) : nil
        }
        return (BundledDictionary(url: directory, termDictionaryURL: listed(DefaultSettings.termDictionaryFileName),
                                  readingIndexURL: listed(DefaultSettings.readingIndexFileName),
                                  readingSharesURL: listed(DefaultSettings.readingSharesFileName),
                                  surfaceIndexURL: listed(DefaultSettings.surfaceIndexFileName)), recording ? record : nil)
    }

    /// 一覧にあるすべてのファイルの属性をまとめた記録．属性を読めないファイルがあれば nil(記録を使わずに確かめる)．
    /// 属性はハッシュを求める前に得る．読んでいるあいだに書き換えられたら更新日時が変わるので，次の起動で確かめ直す
    private static func record(of entries: [Entry], in directory: URL, expectedManifestSHA256: String) -> VerificationRecord.Entry? {
        let stamps = FileDigest.stamps(of: entries.map(\.path), in: directory)
        var named: [(name: String, stamp: FileStamp)] = []
        named.reserveCapacity(entries.count)
        for (entry, stamp) in zip(entries, stamps) {
            guard let stamp else { return nil }
            named.append((entry.path, stamp))
        }
        return VerificationRecord.Entry(location: directory.path, expectedSHA256: expectedManifestSHA256, files: FileStamp.digest(of: named))
    }

    /// 辞書のファイルが前と同じかを見分ける値．ディレクトリのすぐ下のファイルと requiredFiles の属性だけを見るので，中身は読まない．読めなければ nil
    static func stamp(of directory: URL) -> String? {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []) + requiredFiles.filter { $0.contains("/") }
        let stamps = names.compactMap { name in FileDigest.stamp(at: url(of: name, in: directory)).map { (name: name, stamp: $0) } }
        return stamps.isEmpty ? nil : FileStamp.digest(of: stamps)
    }

    private static func url(of path: String, in directory: URL) -> URL {
        path.split(separator: "/").reduce(directory) { $0.appendingPathComponent(String($1)) }
    }

    /// 一覧の 1 行(並べた仕事に渡すため Sendable にする)
    private struct Entry: Sendable {
        let sha256: String
        let path: String

        init(_ entry: (sha256: String, path: String)) {
            sha256 = entry.sha256
            path = entry.path
        }
    }

    /// 一覧の 1 つのファイルを，ふつうのファイルとして 1 度だけ開いて読み，大きさの上限を守ってハッシュを比べる．合わなければ理由を返す
    private static func check(_ entry: Entry, in directory: URL,
                              digest: (FileHandle, Int) throws(FileDigest.TooLarge) -> String) -> VerificationError? {
        guard let (file, _) = FileDigest.openRegularFile(at: url(of: entry.path, in: directory)) else { return .fileNotFound }
        let sha256: String
        do {
            sha256 = try digest(file, DefaultSettings.maximumBundledDictionaryFileBytes)
        } catch {
            return .fileTooLarge
        }
        return sha256 == entry.sha256 ? nil : .hashMismatch
    }

    /// 一覧の 1 行は「SHA-256(小文字の 16 進 64 桁)<空白 2 つ>ディレクトリからの相対パス(区切りは /)」
    static func parse(_ text: String) throws(VerificationError) -> [(sha256: String, path: String)] {
        var entries: [(sha256: String, path: String)] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let parts = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, parts[1].hasPrefix(" ") else { throw .malformedManifest }
            let hash = String(parts[0])
            let path = String(parts[1].dropFirst())
            guard hash.count == 64, hash.unicodeScalars.allSatisfy({ ("0"..."9").contains($0) || ("a"..."f").contains($0) }) else {
                throw .malformedManifest
            }
            // ディレクトリの外を指すパス(絶対パス・..・\ を含むもの)は受け付けない
            let components = path.split(separator: "/", omittingEmptySubsequences: false)
            guard !path.isEmpty, !path.contains("\\"), !path.contains(":"),
                components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { throw .malformedManifest }
            entries.append((hash, path))
        }
        return entries
    }
}
