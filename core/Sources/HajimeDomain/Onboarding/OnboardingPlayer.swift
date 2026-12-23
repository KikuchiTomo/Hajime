/// 場面(pages.json の steps)を，時間で切り替わるコマの並びにする．画面には触らない．
/// Windows と Linux の settings::onboarding::player と同じ規則で，同じコマになることを design/onboarding/frames.json で確かめる．
/// 場面の文字は見本だけで，利用者の入力は使わない
public struct OnboardingPlayer: Sendable {
    /// コマの長さ(ミリ秒．tokens の motion.onboarding)
    public struct Pace: Sendable, Equatable, Decodable {
        /// 1 字を打つ間隔
        public let keystroke: Double
        /// キーを押して見せる時間
        public let press: Double
        /// 場面を見せておく時間
        public let hold: Double
        /// 英数入力の文字を打ち始めるまでの間
        public let lead: Double
        /// 設定の秒数だけ待つ場面の，いちばん短い時間
        public let meter: Double

        public init(keystroke: Double, press: Double, hold: Double, lead: Double, meter: Double) {
            self.keystroke = keystroke
            self.press = press
            self.hold = hold
            self.lead = lead
            self.meter = meter
        }
    }

    /// 書式を今の値にしたものを読むときの，名前の頭
    public static let templatePrefix = "@template:"

    /// 設定の値を読む関数．「@os」「@dateSlash」などの，設定ではない値も答える
    public typealias Get = (String) -> JSONValue?

    private let page: OnboardingGuide.Page
    private let pace: Pace

    public init(page: OnboardingGuide.Page, pace: Pace) {
        self.page = page
        self.pace = pace
    }

    /// 今の設定で見せるコマの並び
    public func frames(_ get: Get) -> [OnboardingFrame] {
        guard let scene = page.scenes.first(where: { matches($0, get) }) ?? page.scenes.last else { return [] }
        var frames: [OnboardingFrame] = []
        var state = OnboardingFrame()
        state.app = page.app
        for raw in scene.steps {
            append(raw.mapValues { resolve($0, get) }, to: &frames, state: &state, get)
        }
        return showingTree(frames, get)
    }

    // MARK: - 設定の値

    /// 値を，vars の map と when で比べる文字にする(3.0 は「3」)
    public static func keyText(_ value: JSONValue) -> String {
        switch value {
        case .string(let text): text
        case .number(let number): number.rounded() == number && abs(number) < 1e15 ? String(Int64(number)) : String(number)
        case .bool(let isOn): String(isOn)
        case .null, .array, .object: ""
        }
    }

    private func matches(_ scene: OnboardingGuide.Page.Scene, _ get: Get) -> Bool {
        (scene.when ?? [:]).allSatisfy { name, wanted in
            let current = get(name).map(Self.keyText) ?? ""
            if case .array(let list) = wanted { return list.contains { Self.keyText($0) == current } }
            return Self.keyText(wanted) == current
        }
    }

    private func variable(_ name: String, _ get: Get) -> JSONValue? {
        guard let variable = page.vars?[name] else { return get(name) }
        if let value = variable.value { return resolve(value, get) }
        // 今の値を求められなければ，書式のまま見せる
        if let template = variable.template { return get(Self.templatePrefix + template) ?? .string(template) }
        guard let source = variable.of, let current = get(source) else { return nil }
        return variable.map?[Self.keyText(current)].map { resolve($0, get) }
    }

    /// {{名前}} を値に置きかえる．文字の全体が {{名前}} なら，値の種類(ウィンドウ・真偽)を保つ
    private func resolve(_ value: JSONValue, _ get: Get) -> JSONValue {
        switch value {
        case .array(let list): return .array(list.map { resolve($0, get) })
        case .object(let object): return .object(object.mapValues { resolve($0, get) })
        case .null, .bool, .number: return value
        case .string(let text):
            var result = ""
            var rest = Substring(text)
            while let start = rest.firstRange(of: "{{"), let end = rest[start.upperBound...].firstRange(of: "}}") {
                let found = variable(String(rest[start.upperBound..<end.lowerBound]), get)
                if start.lowerBound == text.startIndex, end.upperBound == text.endIndex {
                    if case .number? = found { return .string(found.map(Self.keyText) ?? "") }
                    return found ?? .null
                }
                result += rest[..<start.lowerBound] + (found.map(Self.keyText) ?? "")
                rest = rest[end.upperBound...]
            }
            return .string(result + rest)
        }
    }

    // MARK: - 場面の 1 行

    private func append(_ step: [String: JSONValue], to frames: inout [OnboardingFrame], state: inout OnboardingFrame, _ get: Get) {
        func number(_ name: String) -> Double? {
            guard case .number(let value)? = step[name], value > 0 else { return nil }
            return value
        }
        func string(_ name: String) -> String? {
            step[name].flatMap(Self.text).flatMap { $0.isEmpty ? nil : $0 }
        }
        func typed(_ key: Character, _ duration: Double) -> OnboardingFrame {
            var frame = state.held(for: duration)
            frame.typed = String(key)
            return frame
        }

        if let keys = string("type") ?? string("lit") {
            let shown = step["type"] == nil ? Self.prefixes(of: keys) : Self.readings(of: keys)
            state.apply(step)
            if step["p"] == nil { state.panel = nil }
            let isKeyboard = state.panelKind == "kb"
            let before = string("pre").map { $0.hasPrefix("_") ? String($0.dropFirst()) : $0 } ?? ""
            let behind = string("post") ?? ""
            for (reading, key) in zip(shown, keys) {
                state.marked = "_" + before + reading + behind
                state.cursor = behind.count
                state.hit = isKeyboard ? key.uppercased() : nil
                frames.append(typed(key, pace.keystroke * (number("slow") ?? 1)))
            }
            if let duration = number("ms") { frames.append(state.held(for: duration)) }
        } else if let keys = string("dt") {
            let base = step["c"].flatMap(Self.text) ?? state.committed
            state.apply(step)
            state.committed = base
            frames.append(state.held(for: pace.lead))
            for (shown, key) in zip(Self.prefixes(of: keys), keys) {
                state.committed = base + shown
                frames.append(typed(key, pace.keystroke))
            }
            if let duration = number("ms") { frames.append(state.held(for: duration)) }
        } else if let name = string("meter") {
            state.apply(step)
            var seconds = 0.0
            if case .number(let value)? = get(name) { seconds = value }
            // 0.1 × 1000 のような端数を落とす
            var frame = state.held(for: max((seconds * 1000).rounded(), pace.meter))
            frame.isMeter = true
            frames.append(frame)
        } else if let duration = number("wait") {
            frames.append(state.held(for: duration))
        } else {
            var keys: [String] = []
            if case .array(let list)? = step["key"] { keys = list.compactMap(Self.text) } else if let key = string("key") { keys = [key] }
            if !keys.isEmpty {
                var pressing = state.held(for: pace.press)
                if let caption = step["cap"].flatMap(Self.text) { pressing.caption = caption }
                pressing.keys = keys
                pressing.isDown = true
                frames.append(pressing)
            }
            state.apply(step)
            var frame = state.held(for: number("ms") ?? pace.hold)
            frame.keys = keys
            frames.append(frame)
        }
    }

    fileprivate static func text(_ value: JSONValue) -> String? {
        value == .null ? nil : keyText(value)
    }

    /// 打った文字の，1 字ずつの途中の形
    private static func prefixes(of text: String) -> [String] {
        text.indices.map { String(text[...$0]) }
    }

    /// keys を 1 つずつ打ったときの，組み立て中の読み(打ちかけのローマ字を含む)．本物のローマ字の組み立てで作る
    static func readings(of keys: String) -> [String] {
        var composition = Composition()
        return keys.map { key in
            composition.insertRomaji(key)
            return composition.displayReading
        }
    }

    // MARK: - ツリー表示

    /// 既定の表示はツリー表示なので，一覧で書いた候補もツリー表示にする(設定が一覧ならそのまま)．
    /// ツリー表示では変換した直後に文節を選んでいるので，次の候補へは，もう 1 回多く下へ移る
    private func showingTree(_ list: [OnboardingFrame], _ get: Get) -> [OnboardingFrame] {
        guard page.keepList != true, get("candidatePresentation") == .string("automatic") else { return list }
        var reading = ""
        // 前のツリー表示で，文節を選んでいたか
        var wasOnTrunk: Bool?
        var frames: [OnboardingFrame] = []
        for var frame in list {
            if frame.marked.hasPrefix("_"), !frame.marked.contains("|") { reading = String(frame.marked.dropFirst()) }
            if frame.panel == nil {
                wasOnTrunk = nil
            } else if frame.panelKind == "list", !frame.marked.isEmpty, case .object(var panel)? = frame.panel,
                      case .number(let index)? = panel["s"], index >= 0 {
                let segments = frame.segments
                let focus = segments.firstIndex { $0.style == .focused } ?? 0
                var first: JSONValue?
                if case .array(let entries)? = panel["a"] { first = entries.first }
                let onTrunk = index == 0 && first == .string(segments[focus].text) && wasOnTrunk != false && !frame.keys.contains("Down")
                // 本物の文字種(v)が書いてあれば，そのまま使う
                if panel["v"] == nil, segments.count == 1, !reading.isEmpty, reading.unicodeScalars.allSatisfy(Self.isHiragana) {
                    panel["v"] = .array([.string(reading), .string(Self.katakana(reading))])
                }
                panel["k"] = .string("tree")
                panel["f"] = .number(Double(focus))
                panel["lv"] = .string(onTrunk ? "trunk" : "cand")
                panel["seg"] = .array(segments.map { .string($0.text) })
                frame.panel = .object(panel)
                if frame.keys == ["Down"], wasOnTrunk == true {
                    // 前のページの候補も通る
                    var position = 1.0
                    if case .number(let value)? = panel["pos"] { position = value }
                    frame.keys = Array(repeating: "Down", count: Int(index + position))
                    if let last = frames.indices.last, frames[last].isDown { frames[last].keys = frame.keys }
                }
                if !frame.isDown { wasOnTrunk = onTrunk }
            }
            frames.append(frame)
        }
        return frames
    }

    private static func isHiragana(_ scalar: Unicode.Scalar) -> Bool {
        ("ぁ"..."ゖ").contains(scalar) || scalar == "ー"
    }

    private static func katakana(_ reading: String) -> String {
        var result = String.UnicodeScalarView()
        for scalar in reading.unicodeScalars {
            let shifted = ("ぁ"..."ゖ").contains(scalar) ? Unicode.Scalar(scalar.value + 0x60) : nil
            result.append(shifted ?? scalar)
        }
        return String(result)
    }

    // MARK: - 動きを減らすとき

    /// 動きを減らすときに見せるコマの番号: 見出しごとの，内容の分かる最後のコマ．見出しが無ければ最後の 1 コマ
    public static func stills(_ frames: [OnboardingFrame]) -> [Int] {
        var stills: [Int] = []
        var best: Int?
        for (index, frame) in frames.enumerated() {
            if !frame.caption.isEmpty, !frame.isDown {
                // 同じ見出しの中では，ウィンドウの出ているコマを残す
                if best.map({ frames[$0].panel != nil && frame.panel == nil }) != true { best = index }
            }
            if index + 1 == frames.count || frames[index + 1].caption != frame.caption {
                if let best { stills.append(best) }
                best = nil
            }
        }
        return stills.isEmpty && !frames.isEmpty ? [frames.count - 1] : stills
    }
}

/// その瞬間の画面のすべて
public struct OnboardingFrame: Sendable, Equatable {
    /// 確定した文字
    public var committed = ""
    /// 入力中の文字(| で文節を分け，頭の印で見え方を決める．segments で分ける)
    public var marked = ""
    /// ウィンドウ(k が種類)
    public var panel: JSONValue?
    /// 入力位置(入力中の文字の末尾からの字数)
    public var cursor = 0
    public var mode: String?
    public var app: String?
    /// 選んだ範囲(確定した文字の何字目から何字目の前まで)
    public var selection: Range<Int>?
    /// 後ろに続く文字
    public var after = ""
    public var caption = ""
    /// キーボードの絵で押しているキー
    public var hit: String?
    /// 押すキー(共通の名前)
    public var keys: [String] = []
    /// キーを押している瞬間(次のコマで結果になる)
    public var isDown = false
    /// 打った 1 字
    public var typed: String?
    /// 設定の秒数だけ待っている
    public var isMeter = false
    /// 見せる時間(ミリ秒)
    public var duration = 0.0

    /// 入力中の文字の見え方
    public enum Style: Sendable, Equatable {
        case reading, converted, focused, corrected
        /// 誤変換の可能性がある
        case uncertain
    }

    public struct Segment: Sendable, Equatable {
        public let text: String
        public let style: Style
    }

    /// 「キー操作」で，利用者がキーを押すまで待つコマか
    public var waits: Bool { isDown || typed != nil }

    public var panelKind: String? {
        guard case .object(let panel)? = panel, case .string(let kind)? = panel["k"] else { return nil }
        return kind
    }

    public var segments: [Segment] {
        guard !marked.isEmpty else { return [] }
        return marked.split(separator: "|", omittingEmptySubsequences: false).map { source in
            let style: Style? = switch source.first {
            case "_": .reading
            case "*": .focused
            case "~": .corrected
            case "?": .uncertain
            default: nil
            }
            return Segment(text: String(style == nil ? source : source.dropFirst()), style: style ?? .converted)
        }
    }

    /// 途中のコマに残していく状態(押したキーと時間は残さない)
    fileprivate func held(for duration: Double) -> OnboardingFrame {
        var frame = self
        frame.keys = []
        frame.isDown = false
        frame.typed = nil
        frame.isMeter = false
        frame.duration = duration
        return frame
    }

    /// step に書いた項目だけを反映する
    fileprivate mutating func apply(_ step: [String: JSONValue]) {
        if let value = step["c"] {
            committed = OnboardingPlayer.text(value) ?? ""
            // 確定したら，書いていないかぎり入力中の文字とウィンドウと選択を消す
            marked = ""
            panel = nil
            selection = nil
        }
        if let value = step["m"] { marked = OnboardingPlayer.text(value) ?? "" }
        if let value = step["p"] { panel = value == .null ? nil : value }
        if case .number(let value)? = step["cur"] { cursor = Int(value) } else if step["m"] != nil { cursor = 0 }
        if let value = step["mode"] { mode = OnboardingPlayer.text(value) }
        if let value = step["app"] { app = OnboardingPlayer.text(value) }
        if let value = step["sel"] {
            selection = nil
            if case .array(let range) = value, range.count == 2, case .number(let start) = range[0], case .number(let end) = range[1], start <= end {
                selection = Int(start)..<Int(end)
            }
        }
        if let value = step["after"] { after = OnboardingPlayer.text(value) ?? "" }
        if let value = step["cap"] { caption = OnboardingPlayer.text(value) ?? "" }
        if let value = step["hit"] { hit = OnboardingPlayer.text(value) }
    }
}
