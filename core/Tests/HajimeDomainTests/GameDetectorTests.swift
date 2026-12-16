import Foundation
import HajimeDomain
import Testing

@Suite("ゲームを見分けて英数のモードにする")
struct GameDetectorTests {
    @Test("既知のゲームの実行ファイルの名前は，大文字と小文字を区別せずに見分ける．ほかのアプリと識別子の無い入力先は見分けない")
    func knownApplications() {
        let detector = GameDetector()
        for application in DefaultSettings.knownGameApplications {
            #expect(detector.reason(forApplication: application) == .knownApplication)
            #expect(detector.reason(forApplication: application.uppercased()) == .knownApplication)
        }
        #expect(detector.reason(forApplication: "notepad.exe") == nil)
        #expect(detector.reason(forApplication: nil) == nil)
        // 名前の一部が同じだけのアプリは見分けない(除外設定の決まりと違い，前方一致にしない)
        #expect(GameDetector(knownApplications: ["game.exe"]).reason(forApplication: "game.exe.launcher.exe") == nil)
    }

    @Test("実行ファイルの名前だけで決まらないゲームは，ウィンドウのクラス名も同じときだけ見分ける")
    func knownWindows() throws {
        let detector = GameDetector()
        for window in DefaultSettings.knownGameWindows {
            #expect(detector.reason(forApplication: window.application, windowClass: window.windowClass) == .knownWindow)
            #expect(detector.reason(forApplication: window.application.uppercased(), windowClass: window.windowClass.lowercased()) == .knownWindow)
            // クラス名が分からない・違うときは見分けない(Java で作ったふつうのアプリを英数にしない)
            #expect(detector.reason(forApplication: window.application) == nil)
            #expect(detector.reason(forApplication: window.application, windowClass: "SunAwtFrame") == nil)
            // 同じクラス名でも，実行ファイルが違えば見分けない(GLFW で作ったふつうのアプリを英数にしない)
            #expect(detector.reason(forApplication: "editor.exe", windowClass: window.windowClass) == nil)
            #expect(detector.reason(forApplication: nil, windowClass: window.windowClass) == nil)
            #expect(Settings().modeProfile(forApplication: window.application, windowClass: window.windowClass) == .imeOff)
            #expect(Settings().modeProfile(forApplication: window.application) == .standard)
        }
    }

    @Test("排他のフルスクリーンで動いているアプリは，一覧に無くてもゲームと見分ける．分からないときと違うときは見分けない")
    func exclusiveFullScreen() {
        let detector = GameDetector()
        #expect(detector.reason(forApplication: "unknown-game.exe", exclusiveFullScreen: true) == .exclusiveFullScreen)
        #expect(detector.reason(forApplication: nil, exclusiveFullScreen: true) == .exclusiveFullScreen)
        #expect(detector.reason(forApplication: "unknown-game.exe", exclusiveFullScreen: false) == nil)
        #expect(detector.reason(forApplication: "unknown-game.exe", exclusiveFullScreen: nil) == nil)
        // 既知の理由が先
        #expect(detector.reason(forApplication: "minecraft.windows.exe", exclusiveFullScreen: true) == .knownApplication)
        var settings = Settings()
        #expect(settings.modeProfile(forApplication: "unknown-game.exe", exclusiveFullScreen: true) == .imeOff)
        #expect(settings.modeProfile(forApplication: "unknown-game.exe", exclusiveFullScreen: false) == .standard)
        // 設定をオフにするか，除外設定に決まりのあるアプリは，見分けを使わない
        settings.profileRules = [ProfileRule(applicationPrefix: "unknown-game.exe", profile: .standard)]
        #expect(!settings.isGame(application: "unknown-game.exe", exclusiveFullScreen: true))
        settings.profileRules = []
        settings.autoDirectModeInGames = false
        #expect(!settings.isGame(application: "unknown-game.exe", exclusiveFullScreen: true))
    }

    @Test("既知のゲームの一覧は小文字で持ち，除外設定の既定の決まりと重ならない")
    func knownApplicationsAreLowercase() {
        let settings = Settings()
        for application in DefaultSettings.knownGameApplications {
            #expect(application == application.lowercased())
            #expect(settings.profile(forApplication: application) == .standard)
        }
    }

    @Test("既定では，既知のゲームに入力先を移すと IME をオフと同じに扱う．ほかのアプリは切り替えない")
    func modeProfileOfKnownGame() throws {
        let game = try #require(DefaultSettings.knownGameApplications.first)
        let settings = Settings()
        #expect(settings.autoDirectModeInGames)
        #expect(settings.modeProfile(forApplication: game) == .imeOff)
        #expect(settings.modeProfile(forApplication: "notepad.exe") == .standard)
        // 入力の扱いは変えない(IME を使わない にはしない．半角/全角で日本語のモードにできる)
        #expect(settings.profile(forApplication: game) == .standard)
    }

    @Test("設定をオフにすると，既知のゲームでも切り替えない")
    func disabled() throws {
        let game = try #require(DefaultSettings.knownGameApplications.first)
        var settings = Settings()
        settings.autoDirectModeInGames = false
        #expect(settings.modeProfile(forApplication: game) == .standard)
    }

    @Test("除外設定に決まりのあるアプリでは，決まりに従い，ゲームの見分けを使わない", arguments: AppProfile.allCases.filter { $0 != .standard })
    func userRuleWins(profile: AppProfile) throws {
        let game = try #require(DefaultSettings.knownGameApplications.first)
        var settings = Settings()
        settings.profileRules = [ProfileRule(applicationPrefix: game, profile: profile)]
        #expect(settings.modeProfile(forApplication: game) == (profile.setsModeOnFocus ? profile : .standard))
    }

    @Test("設定のファイルに項目が無ければ既定(オン)で読み，オフにした値は書いて読み戻せる")
    func coding() throws {
        var object = try SettingsCoding.object(of: Settings())
        object["autoDirectModeInGames"] = nil
        #expect(try SettingsCoding.decode(JSONEncoder().encode(JSONValue.object(object))).autoDirectModeInGames == DefaultSettings.autoDirectModeInGames)
        var settings = Settings()
        settings.autoDirectModeInGames = false
        let written = try SettingsCoding.object(of: settings)
        #expect(try !SettingsCoding.decode(JSONEncoder().encode(JSONValue.object(written))).autoDirectModeInGames)
    }
}
