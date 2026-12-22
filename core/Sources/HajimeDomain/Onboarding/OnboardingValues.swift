/// ウィザードで選ぶ設定の値．「基本の設定」で選んだ値は章を終えるときにまとめて書き，機能の紹介では変えるたびに書く．
/// 「@」で始まる項目は，複数の値をまとめたもの(入力モードの切り替えキーとプリセットは，キー設定の表に写す)．
/// Windows と Linux の settings::onboarding::values と同じ決まり
public struct OnboardingValues: Sendable, Equatable {
    /// 入力モードの切り替えキー(ModeSwitchStyle)
    public static let modeSwitch = "@switch"
    /// キー設定のプリセット(KeymapPreset)
    public static let keymapPreset = "@keymapPreset"
    private static let theme = "theme"

    /// 今日の日付．日付の見本に使う
    public struct Today: Sendable, Equatable {
        public let year: Int
        public let month: Int
        public let day: Int

        public init(year: Int, month: Int, day: Int) {
            self.year = year
            self.month = month
            self.day = day
        }

        private func padded(_ number: Int) -> String { number < 10 ? "0\(number)" : String(number) }

        fileprivate func value(_ name: String) -> JSONValue? {
            switch name {
            case "@dateSlash": .string("\(year)/\(padded(month))/\(padded(day))")
            case "@dateHyphen": .string("\(year)-\(padded(month))-\(padded(day))")
            case "@dateKanji": .string("\(year)年\(month)月\(day)日")
            default: nil
            }
        }
    }

    private let today: Today
    /// 選んだが，まだ書いていない値(基本の設定)
    private var pending: [String: JSONValue] = [:]
    /// ウィザードで触れた項目(仮に見せる値を使わない)
    private var touched: Set<String> = []

    public init(today: Today) {
        self.today = today
    }

    // MARK: - 読む

    /// 書いてある値．名前が無いか，当てはまる選択肢が無ければ nil
    public static func value(_ name: String, in settings: Settings) -> JSONValue? {
        switch name {
        case modeSwitch: ModeSwitchStyle.current(in: settings.keymap).map { .string($0.rawValue) }
        case keymapPreset: preset(of: settings.keymap).map { .string($0.rawValue) }
        default: OnboardingField.named(name)?.read(settings)
        }
    }

    /// 選択肢に「既定」を付ける値．プリセットには付けない
    public static func defaultValue(_ name: String) -> JSONValue? {
        name == keymapPreset ? nil : value(name, in: DefaultSettings.settings)
    }

    /// 今の値(まだ書いていなければ選んだ値)
    public func current(_ name: String, in settings: Settings) -> JSONValue? {
        pending[name] ?? Self.value(name, in: settings)
    }

    /// 見本で使う値．既定がオフの機能は，設定に触れるまでページの show の値を仮に見せる
    public func shown(_ name: String, on page: OnboardingGuide.Page, in settings: Settings) -> JSONValue? {
        if name == "@os" { return .string("mac") }
        if let date = today.value(name) { return date }
        if let assumed = page.show?[name], !touched.contains(name) { return assumed }
        return current(name, in: settings)
    }

    /// 仮の値で見せているか(「設定がオンの場合の動作」と添える)
    public func isAssumed(on page: OnboardingGuide.Page, in settings: Settings) -> Bool {
        (page.show ?? [:]).contains { name, value in !touched.contains(name) && current(name, in: settings) != value }
    }

    /// カスタムテーマを使っていて，まだどのテーマも選んでいないか
    public func keepsCustomTheme(in settings: Settings) -> Bool {
        pending[Self.theme] == nil && settings.activeCustomTheme != nil
    }

    // MARK: - 選ぶ

    /// 選んで，あとでまとめて書く(基本の設定)
    public mutating func choose(_ name: String, _ value: JSONValue) {
        touched.insert(name)
        pending[name] = value
    }

    /// すぐに書いた(機能の紹介)
    public mutating func touch(_ name: String) {
        touched.insert(name)
    }

    /// 「推奨設定で開始」: 基本の設定の項目をすべて既定の値にする
    public mutating func chooseRecommended(_ guide: OnboardingGuide) {
        guard let first = guide.chapters.first else { return }
        for name in guide.pages[guide.pages(in: first)].flatMap({ $0.set ?? [] }) {
            if let value = Self.defaultValue(name) { choose(name, value) }
        }
    }

    public var hasPending: Bool { !pending.isEmpty }

    /// まだ書いていない値を settings に写す．触れていない項目は変えない
    public func apply(to settings: inout Settings) {
        for (name, value) in pending { Self.write(value, to: name, in: &settings) }
    }

    /// 書き終えた
    public mutating func saved() {
        pending = [:]
    }

    /// name の値を settings に書く．書けない値なら変えずに false
    @discardableResult
    public static func write(_ value: JSONValue, to name: String, in settings: inout Settings) -> Bool {
        switch name {
        case modeSwitch:
            guard case .string(let text) = value, let style = ModeSwitchStyle(rawValue: text) else { return false }
            settings.keymap = style.applied(to: settings.keymap)
            return true
        case keymapPreset:
            guard case .string(let text) = value, let preset = KeymapPreset(rawValue: text) else { return false }
            // 切り替えキーの選び方は，プリセットを替えても残す
            let style = ModeSwitchStyle.current(in: settings.keymap)
            settings.keymap = preset.keymap
            if let style, style != ModeSwitchStyle.current(in: settings.keymap) { settings.keymap = style.applied(to: settings.keymap) }
            return true
        default:
            guard OnboardingField.named(name)?.write(value, &settings) == true else { return false }
            // テーマを選んだらカスタムテーマを外す
            if name == theme { settings.customThemeID = nil }
            return true
        }
    }

    /// 今のキー設定の表と同じプリセット(切り替えキーの行は，プリセットの違いに数えない)．利用者が変えていれば nil
    private static func preset(of keymap: Keymap) -> KeymapPreset? {
        let wanted = ModeSwitchStyle.recommended.applied(to: keymap)
        return KeymapPreset.allCases.first { ModeSwitchStyle.recommended.applied(to: $0.keymap) == wanted }
    }

    /// 選択肢の中で，macOS で選べるもの．macOS が持たないキー配列は，選んでいるときだけ残す(設定の画面と同じ)
    public static func options(of name: String, setting: OnboardingGuide.Setting, current: JSONValue?) -> [OnboardingGuide.Setting.Option] {
        let options = setting.options ?? []
        guard name == "keyboardLayout" else { return options }
        return options.filter { KeyboardLayout(rawValue: $0.value)?.isProvidedByMacOS == true || current == .string($0.value) }
    }
}
