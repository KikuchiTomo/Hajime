#if os(Linux) || os(Windows)
import Foundation
#if os(Windows)
import CWindowsHash
#else
import Glibc
#endif
import HajimeApplication
import HajimeDomain

/// 本人の記録(FileVerificationRecordStore)に，入れるときに確かめた記録(hajime-engine-host --verify-installation)を足して読む．
/// これがあると，入れたあとの初めての起動でも，モデルと辞書(合わせて数百 MB)のハッシュを求めずに済む(ADR 0017)．
///
/// パッケージの記録は，管理者(root)が持ち，ほかの人が書けないファイルだけを使う．それを書ける人は，実行ファイルも辞書も書き換えられるので，
/// 使っても守りは弱くならない(Windows では，SYSTEM か Administrators が持つファイルだけを使う．ふつうの利用者は，その持ち主のファイルを作れない)．使うときも，ファイルの大きさ・更新日時・ファイル ID が記録と同じかは毎回比べる
public struct InstalledVerificationRecordStore: VerificationRecordStoring {
    /// インストール先に置く記録の名前
    public static let fileName = "verification-record.json"

    private let own: any VerificationRecordStoring
    private let installed: URL
    private let appVersion: String

    public init(own: any VerificationRecordStoring, installed: URL, appVersion: String) {
        self.own = own
        self.installed = installed
        self.appVersion = appVersion
    }

    public func load() -> VerificationRecord? {
        let mine = own.load()
        let shipped = Self.read(installed)?.entries(for: appVersion) ?? [:]
        guard !shipped.isEmpty else { return mine }
        return VerificationRecord(appVersion: appVersion, entries: shipped.merging(mine?.entries(for: appVersion) ?? [:]) { _, mine in mine })
    }

    public func save(_ record: VerificationRecord) { own.save(record) }

    /// 入れるときに確かめた記録を書く．入れる処理(root か SYSTEM)から呼ぶ．どの利用者も読めて，書けるのは持ち主だけにする
    /// (Windows では，Program Files の権限を引き継ぐので何もしなくてよい)
    public static func write(_ record: VerificationRecord, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(record).write(to: url, options: .atomic)
        #if !os(Windows)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        #endif
    }

    #if os(Windows)
    static func read(_ url: URL) -> VerificationRecord? {
        let isOwnedBySystem = url.withUnsafeFileSystemRepresentation { path in
            path.map { String(cString: $0).withCString(encodedAs: UTF16.self) { hajime_file_is_owned_by_system($0) == 1 } } ?? false
        }
        guard isOwnedBySystem, let handle = try? FileHandle(forReadingFrom: url),
              let data = try? handle.read(upToCount: DefaultSettings.maximumVerificationRecordBytes) else { return nil }
        return try? JSONDecoder().decode(VerificationRecord.self, from: data)
    }
    #else
    static func read(_ url: URL, owner: uid_t = 0) -> VerificationRecord? {
        let descriptor = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var status = stat()
        guard fstat(descriptor, &status) == 0, status.st_mode & S_IFMT == S_IFREG, status.st_uid == owner, status.st_mode & 0o022 == 0,
              status.st_size <= DefaultSettings.maximumVerificationRecordBytes,
              let data = try? handle.read(upToCount: DefaultSettings.maximumVerificationRecordBytes) else { return nil }
        return try? JSONDecoder().decode(VerificationRecord.self, from: data)
    }
    #endif
}
#endif
