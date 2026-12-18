import Foundation
import HajimeDomain
@testable import HajimeEngine
import Testing

/// 同梱する言語モデルは外から取得するので，大きさとハッシュが合わないファイルを使わないことを確かめる
@Suite("言語モデルの確認")
struct LanguageModelFileTests {
    /// 項目が 1 つの 2-gram のデータ(確かめるのはファイルの扱いなので，並びのハッシュは仮の値)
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

    /// 並びの数が count のデータ．どの並びの点も probability にする．「あ」の点を見分けに使えるよう，その並びのキーを含める
    private func table(count: Int, probability: Float) -> Data {
        var key: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in [UInt8(1)] + Array("あ".utf8) { key = (key ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        let keys = (Set((1..<UInt64(count)).map { $0 &* 0x9e37_79b9_7f4a_7c15 }).union([key])).sorted()
        var data = Data(Array("HJLM1".utf8) + [0, 0, 0])
        func append<T>(_ value: T) { withUnsafeBytes(of: value) { data.append(contentsOf: $0) } }
        append(UInt32(1).littleEndian)
        append(UInt32(keys.count).littleEndian)
        append(Float(-12).bitPattern.littleEndian)
        append(Float(-1).bitPattern.littleEndian)
        for key in keys { append(key.littleEndian) }
        for _ in keys { append(probability.bitPattern.littleEndian) }
        return data
    }

    @Test("R-25: データを引いているあいだでも，更新で新しいデータに置き換えられる．引いているデータの点は変わらず，古いデータは引き終えれば消せる")
    func replacedWhileOpen() throws {
        let url = try write(table(count: 50_000, probability: -3))
        let old = url.appendingPathExtension("old")
        defer { for file in [url, old] { try? FileManager.default.removeItem(at: file) } }
        func score(_ model: CharacterNGramModel) -> Float { model.logProbability(of: "あ", after: "", countsEnd: false) }
        var running: CharacterNGramModel? = try LanguageModelFile.load(at: url)
        let before = try score(#require(running))
        // インストーラーと同じく，使われているファイルの名前を変えてから，同じ名前で新しいファイルを置く
        try FileManager.default.moveItem(at: url, to: old)
        try table(count: 50_000, probability: -5).write(to: url)
        #expect(try score(LanguageModelFile.load(at: url)) != before)
        #expect(try score(#require(running)) == before)
        #if os(Windows)
        // Windows では，引いているあいだは消せない．インストーラーは再起動で消す．失敗しても，引いているデータは壊れない
        #expect(throws: (any Error).self) { try FileManager.default.removeItem(at: old) }
        #expect(try score(#require(running)) == before)
        #endif
        // 引き終えれば消せる(次に起動したときに，前のデータが残らない)
        running = nil
        try FileManager.default.removeItem(at: old)
        #expect(!FileManager.default.fileExists(atPath: old.path))
        #expect(try score(LanguageModelFile.load(at: url)) != before)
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

    @Test("R-25: 大きさが同じでも中身が違えば，データの形が正しくても使わない")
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

    @Test("R-25: 同梱の言語モデルと違うファイルは，データの形が正しくても使わない")
    func rejectsUnpinnedTable() throws {
        let url = try write(table)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(throws: LanguageModelFile.LoadError.unverified(.sizeMismatch(actual: table.count))) { try LanguageModelFile.verified(at: url) }
    }

    @Test("R-25: ハッシュが合ってもデータの形が違えば使わない")
    func invalidTable() throws {
        let broken = Data("abc".utf8)
        let url = try write(broken)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(throws: LanguageModelFile.LoadError.invalid) { try verified(url, size: broken.count, sha256: FileDigest.sha256(of: broken)) }
    }

    @Test("R-25: 起動のときにデータが無いか合わなければ，探索のデータを使わない結果にする．渡さなければ確かめない")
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
