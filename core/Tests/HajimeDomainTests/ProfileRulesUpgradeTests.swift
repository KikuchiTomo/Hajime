import Foundation
@testable import HajimeDomain
import Testing

@Suite("あとから足した標準のアプリを保存した一覧にも足す設定の引き上げ(バージョン 23 → 24)")
struct ProfileRulesUpgradeTests {
    private let previous = DefaultSettings.terminalRules + DefaultSettings.programmingRules

    private func upgraded(_ rules: [ProfileRule], version: Int = 23) throws -> [ProfileRule] {
        var object = try SettingsCoding.object(of: Settings())
        object["profileRules"] = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(rules))
        object[SettingsSchema.versionKey] = .number(Double(version))
        return try SettingsCoding.decode(JSONEncoder().encode(JSONValue.object(object))).profileRules
    }

    @Test("標準のまま保存した一覧は，今の標準の一覧になる")
    func standard() throws {
        #expect(try upgraded(previous) == DefaultSettings.settings.profileRules)
        #expect(try upgraded(previous, version: 5) == DefaultSettings.settings.profileRules)
    }

    @Test("利用者の決まりは並びも扱いも変えず，利用者の決まりが当たるアプリには足さない")
    func custom() throws {
        let mine = [ProfileRule(applicationPrefix: "PuTTY.exe", profile: .direct), ProfileRule(applicationPrefix: "org.gnu.", profile: .imeOff)]
        let rules = mine + previous.dropLast()
        let result = try upgraded(rules)
        #expect(Array(result.prefix(rules.count)) == rules)
        #expect(!result.contains(ProfileRule(applicationPrefix: "putty.exe", profile: .terminal)))
        #expect(!result.contains(ProfileRule(applicationPrefix: "org.gnu.Emacs", profile: .programming)))
        #expect(result.contains(ProfileRule(applicationPrefix: "ttermpro.exe", profile: .terminal)))
        // 利用者が消した標準のアプリは戻さない
        #expect(!result.contains(previous[previous.count - 1]))
    }

    @Test("前の標準のアプリを消したり扱いを変えたりしていれば，名前の前が同じ別の OS のアプリも足さない")
    func samePrefix() throws {
        let code = ProfileRule(applicationPrefix: "code", profile: .programming)
        let windows = try #require(previous.first { $0.applicationPrefix.lowercased() == "code.exe" })
        #expect(try upgraded(previous).contains(code))
        // 「code」の決まりは code.exe にも当たるので，消した code.exe が戻ることになる
        #expect(try !upgraded(previous.filter { $0 != windows }).contains(code))
        let changed = previous.map { $0 == windows ? ProfileRule(applicationPrefix: $0.applicationPrefix, profile: .imeOff) : $0 }
        #expect(try !upgraded(changed).contains(code))
    }

    @Test("標準のアプリを全部消した一覧と，今のバージョンで保存した一覧には足さない")
    func untouched() throws {
        #expect(try upgraded([]).isEmpty)
        let mine = [ProfileRule(applicationPrefix: "com.example.editor", profile: .programming)]
        #expect(try upgraded(mine) == mine)
        #expect(try upgraded(previous, version: SettingsSchema.currentVersion) == previous)
    }

    @Test("標準の一覧に，同じアプリを重ねて書いていない")
    func noDuplicates() {
        let names = DefaultSettings.settings.profileRules.map { $0.applicationPrefix.lowercased() }
        #expect(Set(names).count == names.count)
    }
}
