import Foundation
#if os(Windows)
import WinSDK
#endif

/// 本人だけが読み書きできるファイルの読み書き(docs/dev/SECURITY-MODEL.md)．設定と使い方の記録で共有する
enum ProtectedFile {
    /// 権限(0600)を付けた一時ファイルに書いてから置き換える．途中で落ちても前の中身が壊れず，
    /// 作ってから権限を変えるあいだにほかのユーザーに読まれることもない．置き換えに失敗したら一時ファイルを消す
    /// - Parameter isRead: url が，読み込まずにファイルのまま引かれているかもしれないか(moveIntoPlace)
    static func write(_ data: Data, to url: URL, isRead: Bool = false) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let temporary = temporaryURL(in: directory)
        do {
            try create(temporary, contents: data)
            try moveIntoPlace(temporary, at: url, isRead: isRead)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
    }

    /// 置き換える前に書く一時ファイルの場所(url と同じフォルダ)．名前は置き換える先によらない短いものにする．
    /// Windows はパスの長さに上限(MAX_PATH の 260 文字)があり，同期のフォルダの長い名前の索引を足すと超えて書けなくなるため
    static func temporaryURL(in directory: URL) -> URL {
        directory.appendingPathComponent(".\(UUID().uuidString).tmp")
    }

    /// 権限(0600)を付けて一時ファイルを作る
    static func create(_ url: URL, contents: Data) throws {
        #if os(Windows)
        // 権限は置くフォルダの ACL に従う．createFile は失敗の理由を返さないので，理由の分かる書き方で書く
        try contents.write(to: url, options: .withoutOverwriting)
        #else
        guard FileManager.default.createFile(atPath: url.path, contents: contents, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        #endif
    }

    /// 書き終えた一時ファイルで url を置き換える(url が無ければ動かす)．失敗しても一時ファイルは消さない
    /// - Parameter isRead: url が，読み込まずにファイルのまま引かれているかもしれないか．Windows では，引かれているファイルを置き換えも消しもできないが，
    ///   名前は変えられる．そこで前のファイルの名前を変えて退け，空いた名前に新しいファイルを置く．退けたファイルは，次に起動したときに消す(discardRetired)
    static func moveIntoPlace(_ temporary: URL, at url: URL, isRead: Bool = false) throws {
        #if os(Windows)
        do {
            try replace(url, with: temporary)
        } catch {
            guard isRead, FileManager.default.fileExists(atPath: url.path) else { throw error }
            let retired = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString)\(retiredSuffix)")
            try FileManager.default.moveItem(at: url, to: retired)
            do {
                try replace(url, with: temporary)
            } catch {
                // 新しいファイルを置けなければ，前のファイルを元の名前に戻す
                try? FileManager.default.moveItem(at: retired, to: url)
                throw error
            }
            // もう引かれていなければ，ここで消える
            try? FileManager.default.removeItem(at: retired)
        }
        #else
        // rename(2) は同じフォルダの中なら一度に置き換える(macOS と Linux で同じ動き)．
        // FileManager.replaceItemAt では，Linux の CI で設定を保存して読み直すテストが通らなかった
        guard rename(temporary.path, url.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        #endif
    }

    private static let retiredSuffix = ".retired"

    /// moveIntoPlace が退けた前のファイルを消す．起動したとき，ファイルを引き始める前に呼ぶ
    static func discardRetired(in directory: URL) {
        #if os(Windows)
        for name in (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [] where name.hasPrefix(".") && name.hasSuffix(retiredSuffix) {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
        #endif
    }

    /// 大きさの上限を確かめながら読む．上限より 1 バイト多くまでだけを読み，超えていれば断る．
    /// ファイルの属性の大きさで確かめると，シンボリックリンクではリンク自体の大きさが返り，上限をすり抜けるため
    static func read(from url: URL, maximumBytes: Int) throws -> Data {
        let handle = try openRegularFile(url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: maximumBytes + 1) ?? Data()
        guard data.count <= maximumBytes else { throw TooLarge(maximumBytes: maximumBytes) }
        return data
    }

    /// 読むために開く．ふつうのファイルでなければ断る(名前付きパイプや FIFO を開いて止まらないように)
    static func openRegularFile(_ url: URL) throws -> FileHandle {
        #if os(Windows)
        guard FileManager.default.fileExists(atPath: url.path) else { throw CocoaError(.fileReadNoSuchFile) }
        guard (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { throw NotRegularFile() }
        return try FileHandle(forReadingFrom: url)
        #else
        // FIFO などを開いて止まらないよう，待たない開き方で開き，ふつうのファイルだけを読む(ZenzaiModel と同じ)
        let descriptor = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOCTTY)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var status = stat()
        guard fstat(descriptor, &status) == 0, (status.st_mode & S_IFMT) == S_IFREG else { throw NotRegularFile() }
        return handle
        #endif
    }

    #if os(Windows)
    static func replace(_ url: URL, with temporary: URL) throws {
        // 失敗の番号は，ほかの処理で上書きされないうちに取る
        let code = temporary.path.withCString(encodedAs: UTF16.self) { source in
            url.path.withCString(encodedAs: UTF16.self) { destination in
                MoveFileExW(source, destination, DWORD(MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) ? DWORD(ERROR_SUCCESS) : GetLastError()
            }
        }
        guard code == ERROR_SUCCESS else { throw ReplaceFailed(code: UInt32(code)) }
    }
    #endif

    /// Windows で一時ファイルを置き換えられなかった．code は Win32 のエラーの番号(場所と中身は含めない)
    struct ReplaceFailed: Error, Equatable {
        var code: UInt32
    }

    struct NotRegularFile: Error, Equatable {}

    struct TooLarge: Error, Equatable {
        var maximumBytes: Int
    }

    /// 読めなかったファイルを脇に置き，置いた場所を返す．既定値で始めたあとで上書きして，利用者の設定を消さないため
    static func setAside(_ url: URL) -> URL? {
        let aside = url.deletingLastPathComponent().appendingPathComponent("\(url.lastPathComponent).unreadable-\(UUID().uuidString)")
        do {
            try FileManager.default.moveItem(at: url, to: aside)
            return aside
        } catch {
            return nil
        }
    }
}
