import Foundation
import HajimeDomain
@testable import HajimeEngine
import Testing

/// 同梱する言語モデルの表は外から取得するので，大きさとハッシュが合わないファイルを使わないことを確かめる
@Suite("言語モデルの表の確認")
struct LanguageModelFileTests {
    /// 項目が 1 つの 2-gram の表(確かめるのはファイルの扱いなので，並びのハッシュは仮の値)
    private var table: Data {
        var data = Data(Array("HJLM1".utf8) + [0, 0, 0])
        func append<T>(_ value: T) { withUnsafeBytes(of: value) { data.append(contentsOf: $0) } }
        append(UInt32(2).littleEndian)
        append(UInt32(1).littleEndian)
        append(Float(-12).bitPattern.littleEndian)
        append(Float(-1).bitPattern.littleEndian)
        append(UInt64(1).littleEndian)
        append(Float(-3).bitPattern.littleEndian)
        return data
    }

    private func write(_ data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-language-model-\(UUID().uuidString).bin")
        try data.write(to: url)
        return url
    }

    private func verified(_ url: URL, size: Int, sha256: String, previous: VerificationRecord.Entry? = nil)
        throws(LanguageModelFile.LoadError) -> (model: CharacterNGramModel, record: VerificationRecord.Entry?) {
        try LanguageModelFile.verified(at: url, expectedSize: size, expectedSHA256: sha256, previous: previous)
    }

    @Test("R-25: 大きさとハッシュが合えば読む")
    func accepts() throws {
        let url = try write(table)
        defer { try? FileManager.default.removeItem(at: url) }
        let result = try verified(url, size: table.count, sha256: FileDigest.sha256(of: table))
        #expect(result.model.order == 2)
        #expect(result.record?.expectedSHA256 == FileDigest.sha256(of: table))
    }

    @Test("R-25: ファイルが無ければ使わない")
    func missing() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-none-\(UUID().uuidString)")
        #expect(throws: LanguageModelFile.LoadError.unverified(.fileNotFound)) {
            try verified(url, size: table.count, sha256: FileDigest.sha256(of: table))
        }
        #expect(throws: LanguageModelFile.LoadError.unverified(.fileNotFound)) { try LanguageModelFile.verified(at: url) }
    }

    @Test("R-25: 大きさが違えば，ハッシュを計算する前に使わない")
    func wrongSize() throws {
        let url = try write(table + Data([0]))
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(throws: LanguageModelFile.LoadError.unverified(.sizeMismatch(actual: table.count + 1))) {
            try verified(url, size: table.count, sha256: FileDigest.sha256(of: table))
        }
    }

    @Test("R-25: 大きさが同じでも中身が違えば，表の形が正しくても使わない")
    func wrongHash() throws {
        var other = table
        other[other.count - 1] ^= 1
        let url = try write(other)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect((try? LanguageModelFile.load(at: url)) != nil)
        #expect(throws: LanguageModelFile.LoadError.unverified(.hashMismatch)) {
            try verified(url, size: table.count, sha256: FileDigest.sha256(of: table))
        }
    }

    @Test("R-25: 同梱の表と違うファイルは，表の形が正しくても使わない")
    func rejectsUnpinnedTable() throws {
        let url = try write(table)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(throws: LanguageModelFile.LoadError.unverified(.sizeMismatch(actual: table.count))) { try LanguageModelFile.verified(at: url) }
    }

    @Test("R-25: ハッシュが合っても表の形が違えば使わない")
    func invalidTable() throws {
        let broken = Data("abc".utf8)
        let url = try write(broken)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(throws: LanguageModelFile.LoadError.invalid) { try verified(url, size: broken.count, sha256: FileDigest.sha256(of: broken)) }
    }

    @Test("R-25: 起動のときに表が無いか合わなければ，表なしの結果にする．渡さなければ確かめない")
    func startupResources() throws {
        let url = try write(table)
        defer { try? FileManager.default.removeItem(at: url) }
        let nowhere = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-none-\(UUID().uuidString)")
        let mismatched = StartupResources.verified(zenzai: nil, fastZenzai: nil, dictionary: nil, languageModel: url)
        #expect(throws: LanguageModelFile.LoadError.unverified(.sizeMismatch(actual: table.count))) { try mismatched.languageModel?.get() }
        let missing = StartupResources.verified(zenzai: nil, fastZenzai: nil, dictionary: nil, languageModel: nowhere)
        #expect(throws: LanguageModelFile.LoadError.unverified(.fileNotFound)) { try missing.languageModel?.get() }
        #expect(StartupResources.verified(zenzai: nil, fastZenzai: nil, dictionary: nil).languageModel == nil)
    }
}
