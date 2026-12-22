import Foundation
import HajimeDomain
@testable import HajimeEngine
import Testing

/// 同梱の辞書は外から取得するので，ファイルごとの SHA-256 の一覧と中身が合わない辞書を使わないことを確かめる
@Suite("同梱の辞書の確認")
struct BundledDictionaryTests {
    /// 「abc」の SHA-256
    private let abcSHA256 = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"

    /// louds/charID.chid(中身は abc)と，それを書いた一覧を持つ小さな辞書を作る．一覧の中身と，一覧の SHA-256 を返す
    private func makeDictionary(manifest: String? = nil) throws -> (directory: URL, manifestSHA256: String) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hajime-dictionary-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("louds"), withIntermediateDirectories: true)
        try Data("abc".utf8).write(to: directory.appendingPathComponent("louds/charID.chid"))
        let text = manifest ?? "\(abcSHA256)  louds/charID.chid\n"
        let data = Data(text.utf8)
        try data.write(to: directory.appendingPathComponent(BundledDictionary.manifestName))
        return (directory, FileDigest.sha256(of: data))
    }

    @Test("一覧とファイルのハッシュが合えば使う")
    func accepts() throws {
        let (directory, manifestSHA256) = try makeDictionary()
        #expect(try BundledDictionary.verified(at: directory, expectedManifestSHA256: manifestSHA256).url == directory)
    }

    @Test("専門用語の辞書(R-29)は，一覧にあって確かめたときだけ使う")
    func termDictionary() throws {
        let (plain, plainSHA256) = try makeDictionary()
        #expect(try BundledDictionary.verified(at: plain, expectedManifestSHA256: plainSHA256).termDictionaryURL == nil)
        let (directory, manifestSHA256) = try makeDictionary(manifest: "\(abcSHA256)  louds/charID.chid\n\(abcSHA256)  terms.tsv\n")
        try Data("abc".utf8).write(to: directory.appendingPathComponent("terms.tsv"))
        let url = try BundledDictionary.verified(at: directory, expectedManifestSHA256: manifestSHA256).termDictionaryURL
        #expect(url == directory.appendingPathComponent("terms.tsv"))
        // 一覧に無いファイルは，置いてあっても使わない
        try Data("abc".utf8).write(to: plain.appendingPathComponent("terms.tsv"))
        #expect(try BundledDictionary.verified(at: plain, expectedManifestSHA256: plainSHA256).termDictionaryURL == nil)
    }

    @Test("予測の索引は，一覧にあって確かめたときだけ使う(索引の無い古い辞書でも使える)")
    func readingIndex() throws {
        let (plain, plainSHA256) = try makeDictionary()
        try Data("abc".utf8).write(to: plain.appendingPathComponent(DefaultSettings.readingIndexFileName))
        #expect(try BundledDictionary.verified(at: plain, expectedManifestSHA256: plainSHA256).readingIndexURL == nil)
        let name = DefaultSettings.readingIndexFileName
        let (directory, manifestSHA256) = try makeDictionary(manifest: "\(abcSHA256)  louds/charID.chid\n\(abcSHA256)  \(name)\n")
        try Data("abc".utf8).write(to: directory.appendingPathComponent(name))
        #expect(try BundledDictionary.verified(at: directory, expectedManifestSHA256: manifestSHA256).readingIndexURL == directory.appendingPathComponent(name))
    }

    @Test("語をその読みで読む割合は，一覧にあって確かめたときだけ使い，形が正しくなければ使わない(辞書はそのまま使える)")
    func readingShares() throws {
        let name = DefaultSettings.readingSharesFileName
        let (plain, plainSHA256) = try makeDictionary()
        try Data("ヒョウ\t氷\t-7\n".utf8).write(to: plain.appendingPathComponent(name))
        #expect(try BundledDictionary.verified(at: plain, expectedManifestSHA256: plainSHA256).readingShares == nil)
        for (text, isValid) in [("ヒョウ\t氷\t-7\n", true), ("abc", false)] {
            let data = Data(text.utf8)
            let (directory, manifestSHA256) = try makeDictionary(manifest: "\(abcSHA256)  louds/charID.chid\n\(FileDigest.sha256(of: data))  \(name)\n")
            try data.write(to: directory.appendingPathComponent(name))
            let dictionary = try BundledDictionary.verified(at: directory, expectedManifestSHA256: manifestSHA256)
            #expect(dictionary.readingSharesURL == directory.appendingPathComponent(name))
            #expect((dictionary.readingShares != nil) == isValid)
        }
    }

    @Test("表記の索引は，一覧にあって確かめたときだけ使う(索引の無い古い辞書でも使える)")
    func surfaceIndex() throws {
        let (plain, plainSHA256) = try makeDictionary()
        try Data("abc".utf8).write(to: plain.appendingPathComponent(DefaultSettings.surfaceIndexFileName))
        #expect(try BundledDictionary.verified(at: plain, expectedManifestSHA256: plainSHA256).surfaceIndexURL == nil)
        let name = DefaultSettings.surfaceIndexFileName
        let (directory, manifestSHA256) = try makeDictionary(manifest: "\(abcSHA256)  louds/charID.chid\n\(abcSHA256)  \(name)\n")
        try Data("abc".utf8).write(to: directory.appendingPathComponent(name))
        #expect(try BundledDictionary.verified(at: directory, expectedManifestSHA256: manifestSHA256).surfaceIndexURL == directory.appendingPathComponent(name))
    }

    @Test("一覧が無ければ使わない")
    func missingManifest() throws {
        let (directory, manifestSHA256) = try makeDictionary()
        try FileManager.default.removeItem(at: directory.appendingPathComponent(BundledDictionary.manifestName))
        #expect(throws: BundledDictionary.VerificationError.manifestNotFound) {
            try BundledDictionary.verified(at: directory, expectedManifestSHA256: manifestSHA256)
        }
    }

    @Test("一覧の SHA-256 が合わなければ使わない")
    func manifestMismatch() throws {
        let (directory, _) = try makeDictionary()
        #expect(throws: BundledDictionary.VerificationError.manifestMismatch) {
            try BundledDictionary.verified(at: directory, expectedManifestSHA256: abcSHA256)
        }
    }

    @Test("一覧にあるファイルの中身が変わっていれば使わない")
    func fileMismatch() throws {
        let (directory, manifestSHA256) = try makeDictionary()
        try Data("abd".utf8).write(to: directory.appendingPathComponent("louds/charID.chid"))
        #expect(throws: BundledDictionary.VerificationError.hashMismatch) {
            try BundledDictionary.verified(at: directory, expectedManifestSHA256: manifestSHA256)
        }
    }

    @Test("一覧にあるファイルが無ければ使わない")
    func fileMissing() throws {
        let (directory, manifestSHA256) = try makeDictionary(manifest: "\(abcSHA256)  louds/charID.chid\n\(abcSHA256)  louds/none.louds\n")
        #expect(throws: BundledDictionary.VerificationError.fileNotFound) {
            try BundledDictionary.verified(at: directory, expectedManifestSHA256: manifestSHA256)
        }
    }

    @Test("合わないファイルがいくつもあれば，一覧の順で最初のファイルの理由で使わない(並べて確かめても理由が変わらない)")
    func firstFailureInManifestOrder() throws {
        let bad = String(repeating: "0", count: 64)
        let lines = (0..<200).map { "\(bad)  louds/f\($0).louds" }.joined(separator: "\n")
        let (directory, manifestSHA256) = try makeDictionary(manifest: "\(abcSHA256)  louds/charID.chid\n\(abcSHA256)  louds/none.louds\n\(lines)\n")
        for index in 0..<200 {
            try Data("x".utf8).write(to: directory.appendingPathComponent("louds/f\(index).louds"))
        }
        for _ in 0..<5 {
            #expect(throws: BundledDictionary.VerificationError.fileNotFound) {
                try BundledDictionary.verified(at: directory, expectedManifestSHA256: manifestSHA256)
            }
        }
    }

    @Test("エンジンが読むのに要るファイルが一覧に無ければ使わない")
    func requiredFileMissing() throws {
        let (directory, manifestSHA256) = try makeDictionary(manifest: "")
        #expect(throws: BundledDictionary.VerificationError.malformedManifest) {
            try BundledDictionary.verified(at: directory, expectedManifestSHA256: manifestSHA256)
        }
    }

    /// 確かめるあいだに，ハッシュを求めたファイルの数・読んだバイト数・同時に求めていたかを数える
    private final class DigestCounter: @unchecked Sendable {
        private let condition = NSCondition()
        private var files = 0, bytes: UInt64 = 0, running = 0, overlapped = false
        private let waitsForPartner: Bool

        /// - Parameter waitsForPartner: 最初の仕事を，ほかの仕事が始まるまで待たせる．時間でなく，重なったかどうかだけを見るため
        ///   (1 つずつ求める作りでは，次の仕事が始まらず，重ならないまま終わる)
        init(waitsForPartner: Bool) { self.waitsForPartner = waitsForPartner }

        var result: (files: Int, bytes: UInt64, overlapped: Bool) { condition.withLock { (files, bytes, overlapped) } }

        func digest(_ file: FileHandle, _ maximumBytes: Int) throws(FileDigest.TooLarge) -> String {
            begin()
            defer { condition.withLock { running -= 1 } }
            let sha256 = try FileDigest.sha256(of: file, maximumBytes: maximumBytes)
            let read = (try? file.offset()) ?? 0
            condition.withLock { bytes += read }
            return sha256
        }

        private func begin() {
            condition.lock()
            defer { condition.unlock() }
            files += 1
            running += 1
            if running > 1 {
                overlapped = true
                condition.broadcast()
            } else if waitsForPartner, files == 1 {
                // 混んだ機械で次の仕事の始まりが遅れても落ちないよう，長く待つ．並べる作りならすぐに終わる
                let deadline = Date(timeIntervalSinceNow: 60)
                while !overlapped, condition.wait(until: deadline) {}
            }
        }
    }

    /// 辞書は数千のファイル(約 800 MB)なので，1 つずつ確かめると初めての起動が遅れる．
    /// かかった時間は機械の速さと混み具合で変わるので，並べて求めたことと，どのファイルも 1 度しか読まないことを数えて確かめる
    @Test("ファイルのハッシュは並べて求め，どのファイルも 1 度だけ読む", .enabled(if: ProcessInfo.processInfo.activeProcessorCount > 1))
    func verifiesInParallel() throws {
        let paths = (0..<40).map { "louds/\($0).louds" } + ["louds/charID.chid"]
        let (directory, manifestSHA256) = try makeDictionary(manifest: paths.map { "\(abcSHA256)  \($0)\n" }.joined())
        defer { try? FileManager.default.removeItem(at: directory) }
        for path in paths { try Data("abc".utf8).write(to: directory.appendingPathComponent(path)) }
        let counter = DigestCounter(waitsForPartner: true)
        let verified = try BundledDictionary.verified(at: directory, expectedManifestSHA256: manifestSHA256, previous: nil, recording: true,
                                                      digest: counter.digest)
        #expect(counter.result.overlapped, "1 つずつ求めている")
        #expect(counter.result.files == paths.count && counter.result.bytes == UInt64(paths.count * 3))
        // 前回と同じファイルなら，次の起動では 1 つも読まない
        let next = DigestCounter(waitsForPartner: false)
        _ = try BundledDictionary.verified(at: directory, expectedManifestSHA256: manifestSHA256, previous: try #require(verified.record), recording: true,
                                           digest: next.digest)
        #expect(next.result.files == 0)
    }

    /// 本物の辞書(make test-zenzai が HAJIME_BUNDLED_DICTIONARY に場所を入れる)が確かめられること
    @Test("取得した本物の辞書を確かめられる．一覧にあるファイルを 1 度ずつだけ読む",
          .enabled(if: ProcessInfo.processInfo.environment["HAJIME_BUNDLED_DICTIONARY"] != nil))
    func acceptsRealDictionary() throws {
        let path = try #require(ProcessInfo.processInfo.environment["HAJIME_BUNDLED_DICTIONARY"])
        let url = URL(fileURLWithPath: path, isDirectory: true)
        let files = try BundledDictionary.parse(String(contentsOf: url.appendingPathComponent(BundledDictionary.manifestName), encoding: .utf8)).map(\.path)
        let bytes = FileDigest.stamps(of: files, in: url).reduce(UInt64(0)) { $0 + UInt64($1?.size ?? 0) }
        let counter = DigestCounter(waitsForPartner: false)
        // 時間は記録に残すだけで，合否には使わない(CI の機械の混み具合で何倍にもなる)
        let elapsed = try ContinuousClock().measure {
            let verified = try BundledDictionary.verified(at: url, expectedManifestSHA256: BundledDictionary.expectedManifestSHA256, previous: nil, recording: false,
                                                          digest: counter.digest)
            #expect(verified.dictionary.url == url)
        }
        print("同梱の辞書の確認にかかった時間: \(elapsed)．\(files.count) ファイル，\(bytes) バイト")
        #expect(counter.result.files == files.count && counter.result.bytes == bytes)
    }

    @Test("ディレクトリの外を指すパスや形の正しくない行を受け付けない", arguments: [
        "/etc/passwd", "../outside", "louds/../../outside", "louds//charID.chid", "./louds/charID.chid", "louds\\charID.chid", "C:/outside",
    ])
    func rejectsUnsafePaths(path: String) {
        #expect(throws: BundledDictionary.VerificationError.malformedManifest) {
            try BundledDictionary.parse("\(abcSHA256)  \(path)\n")
        }
    }

    @Test("ハッシュの形が正しくない行を受け付けない", arguments: ["ABC", String(repeating: "g", count: 64), String(repeating: "A", count: 64)])
    func rejectsMalformedHashes(hash: String) {
        #expect(throws: BundledDictionary.VerificationError.malformedManifest) {
            try BundledDictionary.parse("\(hash)  louds/charID.chid\n")
        }
    }
}
