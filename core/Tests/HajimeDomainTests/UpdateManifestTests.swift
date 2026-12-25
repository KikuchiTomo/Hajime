import Foundation
import Testing
@testable import HajimeDomain

@Suite("R-19: 更新の確認で読む最新のバージョンの知らせ")
struct UpdateManifestTests {
    private static let digest = String(repeating: "ab", count: 32)
    private static let base = "https://haji.men/download/"

    private static func json(version: String = "0.2.7", macos: String = "v0.2.7/Hajime-0.2.7.pkg", sha256: String = digest,
                             releases: String = """
                             [{"version":"0.2.7","date":"2026-11-11","notes":"7"},{"version":"0.2.5","date":"2026-11-04","notes":"5"},
                              {"version":"0.2.6","date":"2026-11-07","notes":"6"},{"version":"x","date":"","notes":"?"}]
                             """) -> Data {
        Data("""
        {"version":"\(version)","files":{"macos":"\(macos)","windows":"v0.2.7/Hajime-0.2.7.msi"},
         "sha256":{"macos":"\(sha256)","windows":"\(digest)"},"releases":\(releases)}
        """.utf8)
    }

    @Test("バージョンを数として比べる")
    func comparesVersions() {
        #expect(ReleaseVersion("0.2.10")! > ReleaseVersion("0.2.9")!)
        #expect(ReleaseVersion("1.0.0")! > ReleaseVersion("0.99.99")!)
        #expect(ReleaseVersion("0.2.7") == ReleaseVersion(major: 0, minor: 2, patch: 7))
        #expect(ReleaseVersion("0.2.7")?.description == "0.2.7")
    }

    @Test("X.Y.Z の形でないバージョンは読まない", arguments: ["v0.2.7", "0.2", "0.2.7.1", "0.2.7-beta", "0..7", "", "0.2.x", "٠.٢.٧"])
    func rejectsMalformedVersions(_ text: String) {
        #expect(ReleaseVersion(text) == nil)
    }

    @Test("配布物の URL と SHA-256 を読む")
    func readsPackage() throws {
        let manifest = try UpdateManifest.decode(Self.json())
        #expect(manifest.version == ReleaseVersion("0.2.7"))
        let package = try #require(manifest.package(for: .macos, baseURL: Self.base))
        #expect(package.url.absoluteString == "https://haji.men/download/v0.2.7/Hajime-0.2.7.pkg")
        #expect(package.fileName == "Hajime-0.2.7.pkg")
        #expect(package.sha256 == Self.digest)
        #expect(manifest.package(for: .windows, baseURL: Self.base)?.fileName == "Hajime-0.2.7.msi")
    }

    @Test("決めた形でない配布物の場所は使わない",
          arguments: ["../Hajime.pkg", "v0.2.7/../../x.pkg", "https://example.com/Hajime.pkg", "v0.2.7/.hidden", "v0.2.7/a/b.pkg",
                      "0.2.7/Hajime.pkg", "v0.2/Hajime.pkg", "v0.2.7/", "v0.2.7/Hajime 0.2.7.pkg", "v0.2.7/Hajime%2F.pkg"])
    func rejectsUnexpectedPaths(_ path: String) throws {
        let manifest = try UpdateManifest.decode(Self.json(macos: path))
        #expect(manifest.package(for: .macos, baseURL: Self.base) == nil)
    }

    @Test("16 進 64 桁でない SHA-256 は使わない", arguments: ["", "abc", String(repeating: "g", count: 64), String(repeating: "a", count: 65)])
    func rejectsMalformedDigests(_ digest: String) throws {
        let manifest = try UpdateManifest.decode(Self.json(sha256: digest))
        #expect(manifest.package(for: .macos, baseURL: Self.base) == nil)
    }

    @Test("https でない置き場所からは取らない")
    func requiresHTTPSBase() throws {
        let manifest = try UpdateManifest.decode(Self.json())
        #expect(manifest.package(for: .macos, baseURL: "http://haji.men/download/") == nil)
    }

    @Test("今のバージョンより新しい変更点だけを新しい順に出し，読めない節は飛ばす")
    func selectsNewerNotes() throws {
        let manifest = try UpdateManifest.decode(Self.json())
        #expect(manifest.notes(newerThan: ReleaseVersion("0.2.5")!).map(\.notes) == ["7", "6"])
        #expect(manifest.notes(newerThan: ReleaseVersion("0.2.7")!).isEmpty)
        #expect(manifest.releases.count == 3)
    }

    @Test("SHA-256 と変更点の無い前の形の知らせも読めるが，配布物は取らない")
    func readsWithoutReleases() throws {
        let data = Data(#"{"version":"0.2.7","files":{"macos":"v0.2.7/Hajime-0.2.7.pkg"}}"#.utf8)
        let manifest = try UpdateManifest.decode(data)
        #expect(manifest.releases.isEmpty)
        #expect(manifest.package(for: .macos, baseURL: Self.base) == nil)
    }

    @Test("形の違う知らせと大きすぎる知らせは読まない")
    func rejectsUnreadable() {
        #expect(throws: UpdateManifestError.unreadable) { try UpdateManifest.decode(Data("{}".utf8)) }
        #expect(throws: UpdateManifestError.unreadable) { try UpdateManifest.decode(Self.json(version: "latest")) }
        let large = Data(count: DefaultSettings.maximumUpdateManifestBytes + 1)
        #expect(throws: UpdateManifestError.tooLarge) { try UpdateManifest.decode(large) }
    }


    // MARK: リリース候補(0.5.0-rc1)

    /// upload_downloads.sh が書く形．label が nil なら正式版(label の鍵を書かない)
    private static func release(_ number: String, label: String?) -> Data {
        let full = number + (label.map { "-\($0)" } ?? "")
        let labelField = label.map { #""label":"\#($0)","# } ?? ""
        return Data("""
        {"version":"\(number)",\(labelField)
         "files":{"macos":"v\(number)/Hajime-IME-\(full).pkg","windows":"v\(number)/Hajime-IME-\(full).msi"},
         "sha256":{"macos":"\(digest)","windows":"\(digest)"},
         "releases":[{"version":"0.5.0","date":"2027-01-20","notes":"final"},
                     {"version":"0.5.0","label":"rc2","date":"2027-01-10","notes":"rc2"},
                     {"version":"0.5.0","label":"rc1","date":"2027-01-01","notes":"rc1"},
                     {"version":"0.4.22","date":"2026-12-25","notes":"0.4.22"}]}
        """.utf8)
    }

    private static func version(_ text: String) throws -> ReleaseVersion {
        try #require(ReleaseVersion(text))
    }

    @Test("リリース候補のバージョンを読み，正式版を同じ数字の候補より新しくする")
    func comparesReleaseCandidates() throws {
        #expect(ReleaseVersion("0.5.0-rc1") == ReleaseVersion(major: 0, minor: 5, patch: 0, candidate: 1))
        #expect(ReleaseVersion("0.5.0-rc12")?.description == "0.5.0-rc12")
        #expect(ReleaseVersion("0.5.0-rc1")?.number == ReleaseVersion("0.5.0"))
        #expect(ReleaseVersion(number: "0.5.0", label: "rc2") == ReleaseVersion("0.5.0-rc2"))
        #expect(ReleaseVersion(number: "0.5.0", label: nil) == ReleaseVersion("0.5.0"))
        let ordered = try ["0.4.22", "0.5.0-rc1", "0.5.0-rc2", "0.5.0-rc9", "0.5.0-rc10", "0.5.0", "0.5.1-rc1", "0.5.1"].map(Self.version)
        for (older, newer) in zip(ordered, ordered.dropFirst()) {
            #expect(older < newer, "\(older) < \(newer)")
        }
    }

    @Test("rc でない印や書き方の違う候補は読まない",
          arguments: ["0.5.0-rc0", "0.5.0-rc01", "0.5.0-rc", "0.5.0-beta1", "0.5.0-", "0.5.0-rc1-rc2", "0.5-rc1", "0.5.0-RC1", "0.5.0~rc1"])
    func rejectsMalformedCandidates(_ text: String) {
        #expect(ReleaseVersion(text) == nil)
    }

    @Test("Info.plist の数字のバージョンと HajimeVersionLabel から入っている版を読む")
    func readsBundleVersion() {
        #expect(ReleaseVersion(bundleInfo: ["CFBundleShortVersionString": "0.5.0", "HajimeVersionLabel": "rc1"]) == ReleaseVersion("0.5.0-rc1"))
        #expect(ReleaseVersion(bundleInfo: ["CFBundleShortVersionString": "0.5.0", "HajimeVersionLabel": ""]) == ReleaseVersion("0.5.0"))
        #expect(ReleaseVersion(bundleInfo: ["CFBundleShortVersionString": "0.4.22"]) == ReleaseVersion("0.4.22"))
        #expect(ReleaseVersion(bundleInfo: ["CFBundleShortVersionString": "0.5.0", "HajimeVersionLabel": "beta"]) == nil)
        #expect(ReleaseVersion(bundleInfo: nil) == nil)
    }

    @Test("前の正式版からリリース候補が見え，配布物は数字のフォルダから取る")
    func offersCandidateToReleasedVersion() throws {
        let manifest = try UpdateManifest.decode(Self.release("0.5.0", label: "rc1"))
        #expect(manifest.version == ReleaseVersion("0.5.0-rc1"))
        #expect(try manifest.version > Self.version("0.4.22"))
        let package = try #require(manifest.package(for: .macos, baseURL: Self.base))
        #expect(package.url.absoluteString == "https://haji.men/download/v0.5.0/Hajime-IME-0.5.0-rc1.pkg")
        #expect(package.fileName == "Hajime-IME-0.5.0-rc1.pkg")
        #expect(manifest.package(for: .windows, baseURL: Self.base)?.fileName == "Hajime-IME-0.5.0-rc1.msi")
        // 知らせのバージョン(rc1)までの，今より新しい節だけ
        #expect(try manifest.notes(newerThan: Self.version("0.4.22")).map(\.notes) == ["rc1"])
        #expect(try manifest.notes(newerThan: Self.version("0.4.22")).first?.version.description == "0.5.0-rc1")
    }

    @Test("同じリリース候補なら最新とする")
    func candidateIsUpToDateWithItself() throws {
        let manifest = try UpdateManifest.decode(Self.release("0.5.0", label: "rc1"))
        #expect(try !(manifest.version > Self.version("0.5.0-rc1")))
        #expect(try manifest.notes(newerThan: Self.version("0.5.0-rc1")).isEmpty)
    }

    @Test("リリース候補から次の候補と正式版が見える")
    func offersNextCandidateAndRelease() throws {
        let rc2 = try UpdateManifest.decode(Self.release("0.5.0", label: "rc2"))
        #expect(try rc2.version > Self.version("0.5.0-rc1"))
        #expect(try rc2.notes(newerThan: Self.version("0.5.0-rc1")).map(\.notes) == ["rc2"])
        let final = try UpdateManifest.decode(Self.release("0.5.0", label: nil))
        #expect(try final.version > Self.version("0.5.0-rc1"))
        #expect(try final.notes(newerThan: Self.version("0.5.0-rc1")).map(\.notes) == ["final", "rc2"])
        #expect(final.package(for: .macos, baseURL: Self.base)?.fileName == "Hajime-IME-0.5.0.pkg")
    }

    @Test("正式版からは同じ数字のリリース候補が見えない", arguments: ["rc1", "rc2", "rc10"])
    func releaseDoesNotSeeCandidates(_ label: String) throws {
        let manifest = try UpdateManifest.decode(Self.release("0.5.0", label: label))
        #expect(try !(manifest.version > Self.version("0.5.0")))
        let next = try UpdateManifest.decode(Self.release("0.5.1", label: "rc1"))
        #expect(try next.version > Self.version("0.5.0"))
    }

    @Test("label の無い知らせは正式版とする")
    func manifestWithoutLabelIsRelease() throws {
        let manifest = try UpdateManifest.decode(Self.release("0.5.0", label: nil))
        #expect(manifest.version == ReleaseVersion("0.5.0"))
        #expect(manifest.version.candidate == nil)
        let null = try UpdateManifest.decode(Data(#"{"version":"0.5.0","label":null,"files":{}}"#.utf8))
        #expect(null.version == ReleaseVersion("0.5.0"))
    }

    @Test("読めない印の知らせは読まない", arguments: ["", "beta1", "rc0", "rc1-x"])
    func rejectsUnknownLabel(_ label: String) {
        let data = Data(#"{"version":"0.5.0","label":"\#(label)","files":{}}"#.utf8)
        #expect(throws: UpdateManifestError.unreadable) { try UpdateManifest.decode(data) }
    }

    @Test("リリース候補の配布物は知らせの数字のフォルダからだけ取る",
          arguments: ["v0.5.0-rc1/Hajime-IME-0.5.0-rc1.pkg", "v0.4.22/Hajime-IME-0.5.0-rc1.pkg", "v0.5.1/Hajime-IME-0.5.0-rc1.pkg",
                      "v0.5.0/Hajime-IME-0.5.0~rc1.pkg", "v0.5.0/rc1/Hajime-IME-0.5.0-rc1.pkg"])
    func rejectsCandidateOutsideFolder(_ path: String) throws {
        let data = Data(#"{"version":"0.5.0","label":"rc1","files":{"macos":"\#(path)"},"sha256":{"macos":"\#(Self.digest)"}}"#.utf8)
        let manifest = try UpdateManifest.decode(data)
        #expect(manifest.package(for: .macos, baseURL: Self.base) == nil)
    }

    /// 配布済みの 0.4.x の読み方の写し(version は X.Y.Z だけ．知らない鍵は Codable が無視する)．0.4.x のコードは変えられないので，ここで形を守る
    private struct ReleasedReader: Decodable {
        var version: String
        var files: [String: String]
        var sha256: [String: String]?
        var releases: [Note]?

        struct Note: Decodable {
            var version: String
            var date: String
            var notes: String
        }

        static func number(_ text: String) -> [Int]? {
            let parts = text.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count == 3 else { return nil }
            let numbers = parts.compactMap { part in part.allSatisfy({ $0.isASCII && $0.isNumber }) && !part.isEmpty ? Int(part) : nil }
            return numbers.count == 3 ? numbers : nil
        }
    }

    @Test("配布済みの版はリリース候補の知らせを 0.5.0 として読み，配布物を取れる")
    func releasedVersionReadsCandidateAsNumber() throws {
        let raw = try JSONDecoder().decode(ReleasedReader.self, from: Self.release("0.5.0", label: "rc1"))
        let latest = try #require(ReleasedReader.number(raw.version))
        #expect(latest == [0, 5, 0])
        #expect(latest.lexicographicallyPrecedes([0, 4, 22]) == false)
        // 0.4.x の isVersionedPath と同じく，フォルダが数字の版で，名前が決まりの文字だけ
        let path = try #require(raw.files["macos"])
        let parts = path.split(separator: "/")
        #expect(parts.count == 2 && parts[0] == "v0.5.0" && ReleasedReader.number(String(parts[0].dropFirst())) != nil)
        #expect(parts[1].unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || ".-_".unicodeScalars.contains($0) })
        // 候補の節も version が読めるので，変更点に v0.5.0 として出る
        #expect(raw.releases?.compactMap { ReleasedReader.number($0.version) }.count == 4)
    }
}
