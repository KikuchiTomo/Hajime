import Testing
@testable import HajimeDomain

@Suite("R-39: 入れ直したことを見分ける印")
struct InstallMarkTests {
    @Test("入れ直すと，済ませた印の名前が変わる．番号が無ければ前の印を使う")
    func names() {
        #expect(InstallMark.name(for: "onboardingCompleted", written: "20261224044333\n") == "onboardingCompleted.20261224044333")
        #expect(InstallMark.name(for: "onboardingCompleted", written: nil) == "onboardingCompleted")
        #expect(InstallMark.name(for: "onboardingCompleted", written: " \n") == "onboardingCompleted")
        #expect(InstallMark.name(for: "a", written: String(repeating: "1", count: 400)).count == 2 + InstallMark.maximumLength)
    }
}
