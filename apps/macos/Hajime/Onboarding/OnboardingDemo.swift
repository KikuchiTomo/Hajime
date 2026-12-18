import Foundation
import HajimeApplication
import HajimeDomain

/// 初期設定の実演の 1 フレーム．入力欄の文字(確定した文字と組み立て中の文字)と，その下に出すウィンドウ
struct DemoFrame: Equatable {
    enum Panel: Equatable {
        case lattice(LatticePanel)
        case list(CandidatePanel)
        case note(Note)
    }

    var committed = ""
    var marked = MarkedText.empty
    var panel: Panel?
    /// 入力欄の横に出すモード表示(「あ」「A」)
    var mode: String?
    /// モード表示を，本物と同じく入力位置の行の上に出すか(macOS の表示と並べて見せるフレーム)
    var modeAbove = false
    /// 入力位置の下に出す，macOS の入力ソースの表示の模型(「あ」「A」)
    var systemMode: String?
    /// 入力欄の上に出すアプリの名前．アプリを切り替える実演で使う
    var application: String?
    /// このフレームで押したキー(「かな」「英数」)．入力欄の右上にキーキャップで出す
    var key: String?
    /// このフレームを見せておく時間(秒)
    var duration: TimeInterval
}

/// 初期設定の各ページの実演の台本．選んでいる設定で中身を変える(補正の度合い・ライブ変換・候補の出し方など)．
/// 打っている途中の読みは，本物のローマ字の組み立て(Composition)にキーを 1 つずつ入れて作る
enum DemoScripts {
    private static var keystroke: TimeInterval { DesignTokens.Motion.Onboarding.keystroke / 1000 }
    private static var hold: TimeInterval { DesignTokens.Motion.Onboarding.hold / 1000 }

    /// appMode は，アプリごとの入力モードのページでポインタを置いた行(そのモードの動きを見せる)
    /// hidesSystemIndicator は，入力モードの表示のページで macOS の表示を止めたあとの見え方を見せるか
    static func frames(for page: OnboardingPage, settings: Settings, spotlight: OnboardingSpotlight? = nil,
                       appMode: AppProfile = .imeOff, hidesSystemIndicator: Bool = false, now: Date = Date()) -> [DemoFrame] {
        // 機能のページでは，ポインタを置いた機能だけを(オフでも)見せる
        if let spotlight, spotlight.page == page { return frames(for: spotlight, now: now) }
        return switch page {
        case .modeSwitch: modeSwitch(settings)
        case .modeIndicator: modeIndicator(settings, hidesSystemIndicator: hidesSystemIndicator)
        case .appModes: appModes(appMode)
        case .correction: correction(settings)
        case .theme: theme()
        case .liveConversion: liveConversion(settings)
        case .presentation: presentation(settings)
        case .characters: characters(settings)
        case .features: features(settings, now: now)
        case .extras: extras(settings)
        // 通信の説明だけのページ．実演は無いので，空の入力欄を見せる
        case .updates: [DemoFrame(duration: hold)]
        }
    }

    // MARK: - 部品

    /// keys を 1 つずつ打ったときの，組み立て中の読み(打ちかけのローマ字を含む)
    static func readings(of keys: String) -> [String] {
        var composition = Composition()
        return keys.map { key in
            composition.insertRomaji(key)
            return composition.displayReading
        }
    }

    private static func typing(_ keys: String, committed: String = "", mode: String? = nil) -> [DemoFrame] {
        readings(of: keys).map { DemoFrame(committed: committed, marked: MarkedText([.init($0, style: .reading)]), mode: mode, duration: keystroke) }
    }

    private static func converted(_ texts: [(String, MarkedText.Style)], committed: String = "", panel: DemoFrame.Panel? = nil) -> DemoFrame {
        DemoFrame(committed: committed, marked: MarkedText(texts.map { .init($0.0, style: $0.1) }), panel: panel, duration: hold)
    }

    private static func pause(_ frame: DemoFrame?, seconds: TimeInterval) -> [DemoFrame] {
        guard var frame else { return [] }
        frame.duration = seconds
        return [frame]
    }

    // MARK: - ページ

    /// メモ(IME のオンオフを記憶)で日本語を打ち，ターミナル(IME をオフ)に切り替えると英数になり，メモに戻すと日本語に戻る
    /// アプリを切り替えたときに，モード表示が選んだカードのとおりに変わるのを見せる
    /// - IME をオフ: メモで日本語を打ち，ターミナルに切り替えると英数になる
    /// - IME をオン: ターミナルで英数を打ち，メモに切り替えると日本語になる
    /// - オンオフを記憶: メモで英数に切り替えてからターミナルに移り，メモに戻ると英数のまま
    private static func appModes(_ appMode: AppProfile) -> [DemoFrame] {
        let direct = UIStrings.ModeIndicator.label(for: InputMode.direct)
        let japanese = UIStrings.ModeIndicator.label(for: InputMode.japanese)
        let notes = UIStrings.Onboarding.demoNotes
        let terminal = UIStrings.Onboarding.demoTerminal
        func inApp(_ frames: [DemoFrame], _ application: String) -> [DemoFrame] {
            frames.map { frame in
                var frame = frame
                frame.application = application
                return frame
            }
        }
        func typed(_ text: String, after committed: String = "", mode: String) -> [DemoFrame] {
            text.indices.map { DemoFrame(committed: committed + String(text[...$0]), mode: mode, duration: keystroke) }
        }
        let japaneseInNotes = [DemoFrame(mode: japanese, duration: hold / 2)] + typing("kyouha", mode: japanese)
            + [converted([("今日は", .converted)]), DemoFrame(committed: "今日は", mode: japanese, duration: hold)]
        switch appMode {
        case .imeOn:
            return inApp([DemoFrame(mode: direct, duration: hold / 2)] + typed("ls", mode: direct)
                         + [DemoFrame(committed: "ls", mode: direct, duration: hold)], terminal)
                + inApp(japaneseInNotes, notes)
        case .remembersMode:
            return inApp(japaneseInNotes + [DemoFrame(committed: "今日は", mode: direct, key: UIStrings.Onboarding.demoKeyEisu, duration: hold / 2)]
                         + typed("OK", after: "今日は", mode: direct), notes)
                + inApp([DemoFrame(mode: direct, duration: hold / 2)] + typed("ls", mode: direct), terminal)
                + inApp([DemoFrame(committed: "今日はOK", mode: direct, duration: hold)], notes)
        case .imeOff, .standard, .programming, .terminal, .direct:
            return inApp(japaneseInNotes, notes)
                + inApp([DemoFrame(mode: direct, duration: hold / 2)] + typed("git status", mode: direct)
                        + [DemoFrame(committed: "git status", mode: direct, duration: hold)], terminal)
        }
    }

    /// 英数で打ち，かなキーで日本語にして打ち，英数に戻す．戻すキーは選んだ使い方で変わる
    /// (分けるなら英数キー，1 つのキーで切り替えるならもう一度かなキー)
    private static func modeSwitch(_ settings: Settings) -> [DemoFrame] {
        let direct = UIStrings.ModeIndicator.label(for: InputMode.direct)
        let japanese = UIStrings.ModeIndicator.label(for: InputMode.japanese)
        let kana = UIStrings.Onboarding.demoKeyKana
        let back = ModeSwitchStyle.current(in: settings.keymap) == .single ? kana : UIStrings.Onboarding.demoKeyEisu
        let english = "Mac で"
        var frames = [DemoFrame(mode: direct, duration: hold / 2)]
        frames += english.indices.map { DemoFrame(committed: String(english[...$0]), mode: direct, duration: keystroke) }
        frames.append(DemoFrame(committed: english, mode: japanese, key: kana, duration: hold / 2))
        frames += typing("nihongo", committed: english, mode: japanese)
        frames.append(converted([("日本語", .converted)], committed: english))
        frames.append(DemoFrame(committed: english + "日本語", mode: japanese, duration: hold / 2))
        frames.append(DemoFrame(committed: english + "日本語", mode: direct, key: back, duration: hold))
        return frames
    }

    /// 入力モードを切り替えたときに出る表示．macOS は入力位置の下に入力ソースの表示を出す．
    /// Hajime IME の表示を使う設定では，Hajime IME の表示(行の上)と macOS の表示(行の下)の両方が出るのを見せ，
    /// macOS の表示を止めたあと(hidesSystemIndicator)は Hajime IME の表示だけを見せる．
    /// Hajime IME の表示を使わない設定では，macOS の表示だけを見せる
    private static func modeIndicator(_ settings: Settings, hidesSystemIndicator: Bool) -> [DemoFrame] {
        modeSwitch(settings).map { frame in
            var frame = frame
            let label = frame.mode
            frame.mode = settings.showsModeIndicator ? label : nil
            frame.modeAbove = true
            frame.systemMode = settings.showsModeIndicator && hidesSystemIndicator ? nil : label
            return frame
        }
    }

    private static func correction(_ settings: Settings) -> [DemoFrame] {
        let keys = "yorosikuonagaisimasu"
        var frames = typing(keys)
        frames += pause(frames.last, seconds: settings.correctionDelay)
        let typed = readings(of: keys).last ?? keys
        guard settings.typoCorrection == .standard else {
            frames.append(converted([("よろしくおながいします", .converted)]))
            return frames
        }
        if settings.correctionSensitivity == .cautious {
            let note = Note(tone: .suggestion, title: "もしかして", subject: "よろしくお願いします", key: "Tab", keyAction: "修正")
            frames.append(converted([("よろしくおながいします", .converted)], panel: .note(note)))
            frames.append(converted([("よろしくお願いします", .converted)]))
        } else {
            let note = Note(tone: .correction, title: "修正", subject: typed, key: "Esc", keyAction: "元に戻す")
            frames.append(converted([("よろしく", .converted), ("お願い", .correction), ("します", .converted)], panel: .note(note)))
        }
        return frames
    }

    private static func theme() -> [DemoFrame] {
        let lattice = SamplePanels.lattice
        return [converted([("私の", .converted), ("名前は", .converted), ("中野です", .focused)], panel: .lattice(lattice))]
    }

    private static func liveConversion(_ settings: Settings) -> [DemoFrame] {
        let keys = "kyouhaiitenkidesune"
        var frames = typing(keys)
        if settings.liveConversion {
            frames += pause(frames.last, seconds: settings.liveConversionDelay)
            frames.append(converted([("今日はいい天気ですね", .converted)]))
        } else {
            frames += pause(frames.last, seconds: hold / 2)
            frames.append(converted([("今日は", .focused), ("いい", .converted), ("天気ですね", .converted)], panel: .lattice(sentenceLattice(focus: 0))))
        }
        frames.append(DemoFrame(committed: "今日はいい天気ですね", duration: hold / 2))
        return frames
    }

    private static func presentation(_ settings: Settings) -> [DemoFrame] {
        var frames = typing("watasinonamaehanakanodesu")
        frames += pause(frames.last, seconds: hold / 3)
        let focus = switch settings.initialFocus {
        case .start: 0
        case .end, .automatic: 2
        }
        let segments = ["私の", "名前は", "中野です"]
        let marked = segments.enumerated().map { ($0.element, $0.offset == focus ? MarkedText.Style.focused : .converted) }
        switch settings.candidatePresentation {
        case .automatic:
            frames.append(converted(marked, panel: .lattice(nameLattice(focus: focus))))
        case .segmentList:
            let entries = [segments[focus], focus == 0 ? "わたしの" : "中のです", focus == 0 ? "ワタシノ" : "なかのです"]
            let list = CandidatePanel(variants: [], selectedVariant: nil, entries: entries.map { .init(text: $0, annotation: nil) },
                                      selectedEntry: 0, focus: .candidate, position: 1, total: entries.count, note: nil)
            frames.append(converted(marked, panel: .list(list)))
        case .list:
            let entries = ["私の名前は中野です", "私の名前は中のです", "わたしのなまえはなかのです"]
            let list = CandidatePanel(variants: [], selectedVariant: nil, entries: entries.map { .init(text: $0, annotation: nil) },
                                      selectedEntry: 0, focus: .candidate, position: 1, total: entries.count, note: nil)
            frames.append(converted([(entries[0], .focused)], panel: .list(list)))
        }
        return frames
    }

    private static func characters(_ settings: Settings) -> [DemoFrame] {
        let comma = settings.punctuation.comma, period = settings.punctuation.period
        let text = "\(settings.brackets.open)はい\(settings.brackets.close)\(comma)\(width("10", settings.numberWidth))時\(settings.slash.text)\(width("11", settings.numberWidth))時\(period)"
        return text.indices.map { DemoFrame(committed: String(text[...$0]), duration: keystroke * 2) } + [DemoFrame(committed: text, duration: hold)]
    }

    private static func features(_ settings: Settings, now: Date) -> [DemoFrame] {
        var frames: [DemoFrame] = []
        func show(_ keys: String, reading: String? = nil, entries: [String], heading: AssociationHeading? = nil) {
            frames += reading.map { [DemoFrame(marked: MarkedText([.init($0, style: .reading)]), duration: hold / 2)] } ?? typing(keys)
            var list = CandidatePanel(variants: [], selectedVariant: nil, entries: entries.map { .init(text: $0, annotation: nil) },
                                      selectedEntry: 0, focus: .candidate, position: 1, total: entries.count, note: nil)
            list.association = heading
            frames.append(converted([(entries[0], .focused)], panel: .list(list)))
        }
        if settings.association {
            show("kawaii", entries: ["愛らしい", "可憐", "愛くるしい", "キュート"],
                 heading: AssociationHeading(headword: "可愛い", label: UIStrings.Onboarding.association, group: 1, groupCount: 1))
        }
        if settings.calculation { show("", reading: "1+2*3=", entries: ["7", "1+2*3=7"]) }
        if settings.postalCodeConversion { show("", reading: "100-0001", entries: ["東京都千代田区千代田", "100-0001"]) }
        if settings.dateConversion {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "ja_JP")
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.dateFormat = "y年M月d日"
            let long = formatter.string(from: now)
            formatter.dateFormat = "y/MM/dd"
            show("kyou", entries: [long, formatter.string(from: now), "今日"])
        }
        return frames.isEmpty ? [DemoFrame(duration: hold)] : frames
    }

    /// 試験的な機能．オンにしたものだけを見せる(うろ覚えの語・変換マクロ・コマンド)
    private static func extras(_ settings: Settings) -> [DemoFrame] {
        let frames = OnboardingSpotlight.items(on: .extras).filter { settings[keyPath: $0.setting] }.flatMap { self.frames(for: $0, now: Date()) }
        return frames.isEmpty ? [DemoFrame(duration: hold)] : frames
    }

    // MARK: - 機能ごとの実演

    /// 候補の一覧のフレーム．選んでいる候補を from から to まで 1 つずつ動かし，最後に確定する(commit が nil なら確定しない)．
    /// command はコマンドの候補の位置と種類．一覧では種類のアイコンとタグを付け，選んでいるあいだは確定のキーで動くことを出す
    private static func choosing(_ entries: [String], from: Int = 0, to: Int, heading: AssociationHeading? = nil, marked: [(String, MarkedText.Style)]? = nil,
                                 command: (index: Int, kind: LauncherCommand.Kind)? = nil, commit: String? = nil) -> [DemoFrame] {
        var frames: [DemoFrame] = []
        let rows = entries.enumerated().map { index, text in
            index == command?.index ? CandidatePanel.Entry(text: text, annotation: CandidatePanel.commandAnnotation, command: command?.kind)
                : CandidatePanel.Entry(text: text, annotation: nil)
        }
        for selected in from...max(from, to) {
            let choosesCommand = selected == command?.index
            var list = CandidatePanel(variants: [], selectedVariant: nil, entries: rows, selectedEntry: selected, focus: .candidate,
                                      position: selected + 1, total: entries.count,
                                      note: choosesCommand ? Note(tone: .info, title: "", key: "Enter", keyAction: "実行") : nil)
            list.association = heading
            let shown = choosesCommand ? DefaultSettings.commandCandidateMark + entries[selected] : entries[selected]
            var frame = converted(marked ?? [(shown, .focused)], panel: .list(list))
            // 選んでいる候補を動かすあいだは短く，最後の候補は長く見せる
            frame.duration = selected == max(from, to) ? hold : hold / 2
            frames.append(frame)
        }
        if let commit { frames.append(DemoFrame(committed: commit, duration: hold)) }
        return frames
    }

    /// 打ちかけの字をそのまま 1 字ずつ見せる(数字や記号はローマ字の組み立てを通さない)
    private static func typingLiterally(_ text: String) -> [DemoFrame] {
        text.indices.map { DemoFrame(marked: MarkedText([.init(String(text[...$0]), style: .reading)]), duration: keystroke * 1.5) }
    }

    /// 一つの機能の実演．オンかどうかによらず，その機能が何をするかを見せる
    static func frames(for spotlight: OnboardingSpotlight, now: Date) -> [DemoFrame] {
        switch spotlight {
        case .association:
            return typing("kawaii") + choosing(["可愛い", "かわいい", "カワイイ"], to: 0)
                + choosing(["愛らしい", "可憐", "愛くるしい", "キュート"], to: 3,
                           heading: AssociationHeading(headword: "可愛い", label: UIStrings.Onboarding.association, group: 1, groupCount: 1), commit: "キュート")
        case .calculation:
            return typingLiterally("1+2*3=") + choosing(["7", "1+2*3=7"], to: 1, commit: "1+2*3=7")
        case .postalCode:
            return typingLiterally("100-0001") + choosing(["東京都千代田区千代田", "100-0001"], to: 0, commit: "東京都千代田区千代田")
        case .date:
            let long = formatted(now, "y年M月d日"), short = formatted(now, "y/MM/dd")
            return typing("kyou") + choosing([long, short, "今日"], to: 1, commit: short)
        case .looseReadings:
            let example = UIStrings.Extras.looseReadingsExample.candidate
            return typing("shanbu-") + choosing(["シャンブー", example, "しゃんぶー"], to: 1, commit: example)
        case .phoneticSpelling:
            let example = UIStrings.Extras.phoneticSpellingExample.candidate
            return typing("kokoa") + choosing(["ココア", example, "ここあ"], to: 1, commit: example)
        case .handShift:
            // 右手も左手も 1 キー右にずれたまま「konnichiha」と打った(QWERTY)
            let keys = "lpmmovjojs"
            var frames = typing(keys)
            frames += pause(frames.last, seconds: hold / 2)
            let note = Note(tone: .correction, title: "修正", subject: keys, key: "Esc", keyAction: "元に戻す")
            frames.append(converted([("こんにちは", .correction)], panel: .note(note)))
            frames.append(DemoFrame(committed: "こんにちは", duration: hold))
            return frames
        case .macros:
            let heading = AssociationHeading(headword: "東京", label: DefaultSettings.macroGroupLabel, group: 1, groupCount: 1)
            return typing("toukyou") + choosing(["東京", "とうきょう", "トウキョウ"], to: 0)
                + choosing(["「東京」", "『東京』", "【東京】", "（東京）", "東京（とうきょう）"], to: 4, heading: heading, commit: "東京（とうきょう）")
        case .dynamicDictionary:
            // 読み「ts」・単語「{datetime:YYYY-MM-DD hh:mm:ss}」を登録したとき(読みはローマ字でもよい)
            let stamp = formatted(now, "yyyy-MM-dd HH:mm:ss")
            return typingLiterally("ts") + choosing([stamp, "ts", "TS"], to: 0, commit: stamp)
        case .commands:
            // 第 1 候補は語のまま．コマンドは 2 番目に並び，選んで確定したときだけ動く(文字は入らない)
            return typing("kuro-do") + choosing(["クロード", UIStrings.Onboarding.commandsExample, "黒戸"], to: 1, command: (1, .openApplication))
                + [DemoFrame(duration: hold)]
        }
    }

    private static func formatted(_ date: Date, _ pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }

    // MARK: - 見本の分岐図

    private static func sentenceLattice(focus: Int) -> LatticePanel {
        let columns: [(String, [String])] = [("今日は", ["今日は", "京は", "教派"]), ("いい", ["いい", "良い", "言い"]), ("天気ですね", ["天気ですね", "転機ですね"])]
        return LatticePanel(columns: columns.enumerated().map { index, column in
            index == focus
                ? .init(text: column.0, alternatives: column.1, selectedAlternative: 0, isFocused: true, isUncertain: false)
                : .init(text: column.0, isFocused: false, isUncertain: false)
        }, position: 1, total: 3)
    }

    private static func nameLattice(focus: Int) -> LatticePanel {
        let columns: [(String, [String])] = [("私の", ["私の", "渡しの", "わたしの"]), ("名前は", ["名前は", "なまえは"]), ("中野です", ["中野です", "中のです", "仲のです", "那珂のです"])]
        return LatticePanel(columns: columns.enumerated().map { index, column in
            index == focus
                ? .init(text: column.0, alternatives: column.1, selectedAlternative: 0, isFocused: true, isUncertain: index == 2)
                : .init(text: column.0, isFocused: false, isUncertain: index == 2)
        }, position: 1, total: columns[focus].1.count)
    }

    private static func width(_ digits: String, _ width: CharacterWidth) -> String {
        guard width == .fullwidth else { return digits }
        return String(digits.unicodeScalars.map { scalar in
            ("0"..."9").contains(scalar) ? Character(UnicodeScalar(scalar.value + 0xFEE0)!) : Character(scalar)
        })
    }
}
