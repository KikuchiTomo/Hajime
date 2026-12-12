import HajimeDomain
import Testing

/// 「.」のあとの語が，拡張子やドメインの末尾か(R-02)
@Suite("ファイル名とドメイン")
struct TypedFileNameTests {
    private func ending(_ keys: String, particles: [String] = ["wo", "de", "ni", "ha"]) -> String? {
        TypedFileName.ending(atHeadOf: keys, isFollowing: { rest in particles.contains(where: rest.hasPrefix) })?.keys
    }

    @Test("いちばん長い拡張子を選び，後ろは名前のあとに続く日本語だけを認める")
    func endings() {
        #expect(ending("json") == "json")
        #expect(ending("jsonwohiraku") == "json")
        #expect(ending("jsde") == "js")
        #expect(ending("tsxwo") == "tsx")
        #expect(ending("comugiko") == nil)
        #expect(ending("gohann") == nil)
        #expect(ending("") == nil)
    }

    @Test("拡張子の種類が分かる．ローマ字として読めてしまうものは別にする")
    func kinds() {
        #expect(TypedFileName.ending(atHeadOf: "yaml", isFollowing: { _ in false })?.kind == .code)
        #expect(TypedFileName.ending(atHeadOf: "pdf", isFollowing: { _ in false })?.kind == .document)
        #expect(TypedFileName.ending(atHeadOf: "go", isFollowing: { _ in false })?.kind == .readable)
    }

    @Test("「.」で始まる名前は，決まった名前と拡張子だけ")
    func dotNames() {
        #expect(TypedFileName.dotName(atHeadOf: "gitignoreni", isFollowing: { $0 == "ni" }) == "gitignore")
        #expect(TypedFileName.dotName(atHeadOf: "env", isFollowing: { _ in false }) == "env")
        #expect(TypedFileName.dotName(atHeadOf: "gohann", isFollowing: { _ in true }) == nil)
    }
}
