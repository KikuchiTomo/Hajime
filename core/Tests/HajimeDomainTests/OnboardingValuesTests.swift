import Testing

@testable import HajimeDomain

/// ウィザードの設定の値の読み書き，見本の進み方，文の直し方
struct OnboardingValuesTests {
    private let guide: OnboardingGuide
    private let defaults = DefaultSettings.settings
    private let pace = OnboardingPlayer.Pace(keystroke: 95, press: 380, hold: 900, lead: 200, meter: 150)

    init() throws {
        guide = try OnboardingGuide.load()
    }

    private func makeValues() -> OnboardingValues { OnboardingValues(today: .init(year: 2026, month: 1, day: 5)) }

    private func page(_ id: String) throws -> OnboardingGuide.Page { try #require(guide.pages.first { $0.id == id }) }

    @Test("すべての設定を名前で読み書きできる")
    func everySettingIsMapped() throws {
        for (name, setting) in guide.settings {
            var candidates: [JSONValue]
            switch setting.kind {
            case .toggle: candidates = [.bool(true), .bool(false)]
            case .pick: candidates = try #require(setting.options).map { .string($0.value) }
            case .num: candidates = [.number(try #require(setting.min)), .number(try #require(setting.max))]
            case .list, .note: continue
            }
            #expect(OnboardingValues.value(name, in: defaults) != nil, "\(name) を読めません")
            // 今の値と違う値から書き始める
            candidates.reverse()
            for value in candidates {
                var settings = defaults
                #expect(OnboardingValues.write(value, to: name, in: &settings), "\(name) に書けません")
                #expect(OnboardingValues.value(name, in: settings) == value, "\(name) に書いた値が違います")
                // ほかの項目を変えない(テーマはカスタムテーマの選択も外す)
                for (other, setting) in guide.settings where other != name && !other.hasPrefix("@") && !name.hasPrefix("@") {
                    guard [.toggle, .pick, .num].contains(setting.kind) else { continue }
                    #expect(OnboardingValues.value(other, in: settings) == OnboardingValues.value(other, in: defaults), "\(name) を書くと \(other) も変わります")
                }
            }
        }
    }

    @Test("数の範囲は設定の既定値を含み，刻みにそろう")
    func numbersContainDefaults() throws {
        for (name, setting) in guide.settings where setting.kind == .num {
            guard case .number(let value)? = OnboardingValues.value(name, in: defaults) else { continue }
            #expect(setting.snapped(value) == value, "\(name)")
        }
    }

    @Test("知らない値と名前は書かない")
    func rejectsUnknown() {
        var settings = defaults
        for (name, value) in [("theme", JSONValue.string("無い")), ("liveConversion", .number(1)), ("無い", .bool(true)), ("@switch", .string("無い"))] {
            #expect(!OnboardingValues.write(value, to: name, in: &settings))
        }
        #expect(settings == defaults)
    }

    @Test("macOS の既定のキー設定は，英数キーとかなキーで分ける")
    func defaultKeymapSeparates() {
        #expect(OnboardingValues.defaultValue(OnboardingValues.modeSwitch) == .string("separate"))
        #expect(OnboardingValues.value(OnboardingValues.keymapPreset, in: defaults) == .string("standard"))
    }

    @Test("推奨設定は基本の設定の項目だけを既定の値にする")
    func recommended() {
        var settings = defaults
        settings.inputStyle = .kana
        settings.theme = .washi
        settings.rereading = true
        settings.keymap = ModeSwitchStyle.single.applied(to: settings.keymap)
        var values = makeValues()
        values.chooseRecommended(guide)
        values.apply(to: &settings)
        #expect(settings.inputStyle == defaults.inputStyle)
        #expect(settings.theme == defaults.theme)
        #expect(ModeSwitchStyle.current(in: settings.keymap) == .separate)
        #expect(settings.rereading)
        // 初めて使う人の設定は変わらない
        var fresh = defaults
        values.apply(to: &fresh)
        #expect(OnboardingValues.value(OnboardingValues.keymapPreset, in: fresh) == .string("standard"))
    }

    @Test("選んだ値は書くまで設定を変えず，見本には使う")
    func pendingValues() throws {
        var values = makeValues()
        values.choose("inputStyle", .string("kana"))
        #expect(values.hasPending)
        #expect(values.shown("inputStyle", on: try page("style"), in: defaults) == .string("kana"))
        var settings = defaults
        values.apply(to: &settings)
        #expect(settings.inputStyle == .kana)
        values.saved()
        #expect(!values.hasPending)
    }

    @Test("テーマを選ぶとカスタムテーマを外し，プリセットを替えても切り替えキーは残す")
    func combinedSettings() {
        var settings = defaults
        settings.customThemeID = "mine"
        OnboardingValues.write(.string("neon"), to: "theme", in: &settings)
        #expect(settings.customThemeID == nil)
        settings.keymap = ModeSwitchStyle.single.applied(to: settings.keymap)
        for preset in KeymapPreset.allCases {
            OnboardingValues.write(.string(preset.rawValue), to: OnboardingValues.keymapPreset, in: &settings)
            #expect(OnboardingValues.value(OnboardingValues.keymapPreset, in: settings) == .string(preset.rawValue))
            #expect(ModeSwitchStyle.current(in: settings.keymap) == .single)
        }
        settings.keymap.entries.removeLast()
        settings.keymap.entries.removeFirst()
        #expect(OnboardingValues.value(OnboardingValues.keymapPreset, in: settings) == nil)
    }

    @Test("既定がオフの機能は，触れるまでオンの動作を見せる")
    func assumedValues() throws {
        let page = try page("reread")
        var values = makeValues()
        #expect(values.shown("rereading", on: page, in: defaults) == .bool(true))
        #expect(values.isAssumed(on: page, in: defaults))
        values.touch("rereading")
        #expect(values.shown("rereading", on: page, in: defaults) == .bool(false))
        #expect(!values.isAssumed(on: page, in: defaults))
    }

    @Test("日付の見本と，macOS に無いキー配列")
    func datesAndLayouts() throws {
        let values = makeValues()
        let page = guide.pages[0]
        #expect(values.shown("@os", on: page, in: defaults) == .string("mac"))
        #expect(values.shown("@dateSlash", on: page, in: defaults) == .string("2026/01/05"))
        #expect(values.shown("@dateHyphen", on: page, in: defaults) == .string("2026-01-05"))
        #expect(values.shown("@dateKanji", on: page, in: defaults) == .string("2026年1月5日"))
        let layout = try #require(guide.settings["keyboardLayout"])
        func names(_ current: String) -> [String] {
            OnboardingValues.options(of: "keyboardLayout", setting: layout, current: .string(current)).map(\.value)
        }
        #expect(!names("system").contains("onishi"))
        #expect(names("onishi").contains("onishi"))
    }

    @Test("macOS で働くページだけにしても，どの章にもページがあり，関連するページはすべてある")
    func limitedToMac() {
        let mac = guide.limited(to: "mac")
        #expect(mac.chapters.allSatisfy { !mac.pages(in: $0).isEmpty })
        #expect(mac.pages.flatMap { $0.see ?? [] }.allSatisfy { mac.pageIndex($0) != nil })
        #expect(mac.overview.allSatisfy { mac.pageIndex($0.page) != nil })
    }

    // MARK: - 文

    @Test("使う文がすべてある")
    func textsExist() {
        for name in ["windowTitle", "list", "close", "skipChapter", "finish", "back", "next", "nextChapter", "start", "details", "operations", "related",
                     "isDefault", "editIn", "pages", "seen", "quick", "quickNote", "asOn", "play", "keys", "try", "again", "pressKey", "typeKeys", "example",
                     "copy", "copied", "newDocument", "scene", "demo", "saveFailed", "addInput", "addInputNote", "addInputFailed", "inputAdded", "inputSwitch"] {
            #expect(guide.ui[name] != nil, "\(name)")
        }
        for name in ["leftThumb", "rightThumb", "device", "outside", "sharedFolder", "calculator", "typed", "learned"] {
            #expect(guide.panel.labels[name] != nil, "\(name)")
        }
    }

    @Test("キーの書き方を macOS の記号にし，単語の書式は残す")
    func keysInTexts() {
        #expect(guide.macText("{Ctrl+Opt+E} で起動") == "⌃⌥E で起動")
        #expect(guide.macText("{Shift+Left} と {Opt}") == "⇧← と ⌥")
        #expect(guide.macText("{date} などの書式") == "{date} などの書式")
        #expect(guide.macText("波括弧 { だけ") == "波括弧 { だけ")
        for page in guide.pages {
            for text in [page.body] + guide.macNotes(page) { #expect(!guide.macText(text).contains("+"), "\(page.id): \(text)") }
        }
    }

    @Test("数に添える文")
    func numberTexts() throws {
        let text = { (name: String, value: Double) in try #require(guide.settings[name]).numberText(value) }
        #expect(try text("liveConversionDelay", 0.4) == "0.4 秒")
        #expect(try text("liveConversionSkipLength", 0) == "オフ")
        #expect(try text("liveConversionSkipLength", 2) == "2 文字以下")
        #expect(try text("paletteScale", 0.8) == "80 %")
        #expect(try #require(guide.settings["liveConversionDelay"]).snapped(0.34) == 0.3)
    }

    // MARK: - 進み方

    private func playback(_ id: String, _ mode: OnboardingPlayback.Mode, still: Bool = false) throws -> OnboardingPlayback {
        let page = try page(id)
        let values = makeValues()
        let frames = OnboardingPlayer(page: page, pace: pace).frames { values.shown($0, on: page, in: defaults) }
        return OnboardingPlayback(frames: frames, mode: mode, reducesMotion: still, loopGap: 900)
    }

    @Test("時間で終わりまで進み，初めに戻る")
    func playsAndLoops() throws {
        var playback = try playback("live", .watch)
        let count = playback.frames.count
        for index in 0..<count {
            #expect(playback.index == index)
            #expect(playback.delay == playback.frames[index].duration + (index + 1 == count ? 900 : 0))
            playback.step()
        }
        #expect(playback.index == 0)
        #expect(playback.panelChange > 0)
    }

    @Test("キー操作では，どのページもキーを押すだけで終わりまで進む", arguments: [true, false])
    func keysAdvance(byWaiting: Bool) throws {
        for page in guide.pages {
            var playback = try playback(page.id, .keys)
            guard playback.frames.contains(where: \.waits) else { continue }
            if playback.frames[0].waits {
                #expect(playback.awaited == playback.frames[0])
                #expect(playback.frame?.marked == "")
            }
            #expect(!playback.press { _ in false })
            var pressed = 0
            var steps = 0
            while playback.index != playback.frames.count - 1, steps < 1000 {
                steps += 1
                if byWaiting ? playback.awaited != nil : playback.press(matching: { _ in true }) {
                    if byWaiting { playback.accept() }
                    pressed += 1
                } else {
                    #expect(playback.delay != nil)
                    playback.step()
                }
            }
            #expect(pressed == playback.frames.count { $0.waits }, "\(page.id)")
        }
    }

    @Test("動きを減らすときは止まった場面を番号で選ぶ")
    func stills() throws {
        var playback = try playback("typo", .watch, still: true)
        #expect(playback.delay == nil)
        #expect(playback.stills.count > 1)
        playback.showStill(0)
        #expect(playback.index == playback.stills[0])
        #expect(try self.playback("typo", .trial, still: true).delay == nil)
    }

    @Test("モード表示は切り替わったコマとその次だけ")
    func modeLabels() throws {
        var playback = try playback("indicator", .watch)
        var labels: [String?] = []
        for _ in playback.frames {
            labels.append(playback.modeLabel)
            playback.step()
        }
        #expect(labels.contains("あ") && labels.contains("A"))
    }
}
