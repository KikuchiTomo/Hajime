#if !os(Windows)
import Foundation
@testable import HajimeEngine
import Testing

/// AI のモデル(nihongoKit)は外から取得するので，大きさとハッシュが合わないファイルを使わないことを確かめる
@Suite("AI のモデルの確認")
struct NihongoKitModelTests {
    /// 「abc」の SHA-256
    private let abcSHA256 = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"

    private func write(_ text: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-model-\(UUID().uuidString).gguf")
        try Data(text.utf8).write(to: url)
        return url
    }

    @Test("大きさとハッシュが合えば使う")
    func accepts() throws {
        let url = try write("abc")
        #expect(try NihongoKitModel.verified(at: url, expectedSize: 3, expectedSHA256: abcSHA256).url == url)
    }

    @Test("評価用に渡した SHA-256 でも，一致したファイルだけを使う(大文字で渡してもよい)")
    func experimental() throws {
        let url = try write("abc")
        #expect(try NihongoKitModel.verified(at: url, experimentalSHA256: abcSHA256.uppercased()).url == url)
        #expect(throws: ModelFileError.hashMismatch) {
            try NihongoKitModel.verified(at: try write("abd"), experimentalSHA256: abcSHA256)
        }
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-none-\(UUID().uuidString)")
        #expect(throws: ModelFileError.fileNotFound) {
            try NihongoKitModel.verified(at: missing, experimentalSHA256: abcSHA256)
        }
    }

    @Test("ファイルが無ければ使わない")
    func missing() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-none-\(UUID().uuidString)")
        #expect(throws: ModelFileError.fileNotFound) {
            try NihongoKitModel.verified(at: url, expectedSize: 3, expectedSHA256: abcSHA256)
        }
    }

    @Test("大きさが違えば，ハッシュを計算する前に使わない")
    func wrongSize() throws {
        let url = try write("abcd")
        #expect(throws: ModelFileError.sizeMismatch(actual: 4)) {
            try NihongoKitModel.verified(at: url, expectedSize: 3, expectedSHA256: abcSHA256)
        }
    }

    @Test("大きさが同じでも中身が違えば使わない")
    func wrongHash() throws {
        let url = try write("abd")
        #expect(throws: ModelFileError.hashMismatch) {
            try NihongoKitModel.verified(at: url, expectedSize: 3, expectedSHA256: abcSHA256)
        }
    }

    @Test("シンボリックリンクはたどった先がふつうのファイルなら使う")
    func symlinkToFile() throws {
        let target = try write("abc")
        let link = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-model-link-\(UUID().uuidString).gguf")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        defer { try? FileManager.default.removeItem(at: link) }
        #expect(try NihongoKitModel.verified(at: link, expectedSize: 3, expectedSHA256: abcSHA256).url == link)
    }

    @Test("リンクの先が /dev/zero やディレクトリなら使わない(読み続けて止まらない)")
    func symlinkToSpecialFile() throws {
        for destination in [URL(fileURLWithPath: "/dev/zero"), FileManager.default.temporaryDirectory] {
            let link = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-model-link-\(UUID().uuidString).gguf")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: destination)
            defer { try? FileManager.default.removeItem(at: link) }
            #expect(throws: ModelFileError.fileNotFound) {
                try NihongoKitModel.verified(at: link, expectedSize: 3, expectedSHA256: abcSHA256)
            }
        }
    }

    @Test("ハッシュは決まった大きさを超えたら読むのをやめる")
    func stopsReadingAtLimit() throws {
        let url = try write("abcdef")
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        #expect(throws: ModelFileError.sizeMismatch(actual: 4)) {
            try ModelFileCheck.sha256(of: handle, maximumBytes: 3)
        }
    }

    @Test("FIFO は開く時点で止まらずに使わない")
    func fifo() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-model-fifo-\(UUID().uuidString)")
        #expect(mkfifo(url.path, 0o600) == 0)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(throws: ModelFileError.fileNotFound) {
            try NihongoKitModel.verified(at: url, expectedSize: 3, expectedSHA256: abcSHA256)
        }
    }
}
#endif
