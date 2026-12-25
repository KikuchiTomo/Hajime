/// 同時打鍵の配列の 1 行．打つキーの組と，出すかな(文字列)．
///
/// 配列の表の形式(DvorakJ・やまぶき R など)から読み込んだ配列は，この行の並びに直して使う(ChordLayoutFile)．
/// キーはキーの位置を表す名前(ChordLayout.keyName)で書く．JIS キーボードの刻印(「q」「;」「,」など)と，親指キーに使う
/// 「space」「henkan」「muhenkan」．出力には，文字のほかに操作も書ける(ChordOutput)
public struct ChordRule: Sendable, Equatable, Hashable, Codable {
    public enum Kind: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
        /// 同時打鍵．keys のキーを，判定時間のあいだに押す(順は問わない)．keys が 1 つなら単打
        case simultaneous
        /// 前置シフト．keys は [シフトのキー，文字のキー]．シフトのキーを先に押して(離してもよい)から，文字のキーを 1 回打つ
        case prefix
        /// 連続シフト．keys は [シフトのキー，文字のキー]．シフトのキーを押しているあいだ，文字のキーを何度打っても出す．
        /// シフトのキーを「shift」にすると，Shift を押しながら打ったときの出力．相互シフトの配列では，文字のキーを 2 つまで書ける
        case held
        /// 同時打鍵の連続シフト．keys は [シフトのキー，文字のキー]．連続シフトに加えて，文字のキーを先に押して
        /// 判定時間のうちにシフトのキーを押しても，同じ文字にする(順を問わない)．シフトのキーを押しているあいだは続く文字のキーにも効く
        case sustained
        /// 相互シフト．keys のキー(2〜3)を押している時間が重なれば，押した順にも時間の長さにもよらず 1 つの組にする(薙刀式)
        case mutual
        /// 相互シフトのうち，最後のキーを除いたキーを押し続けているあいだ，続く文字のキーにも効くもの(濁音のキーなど)
        case mutualShift

        /// 相互シフトの種類か．この行のある配列は，時間でなくキーの重なりで判定する(MutualChordJudge)
        public var isMutual: Bool { self == .mutual || self == .mutualShift }
    }

    public var keys: [String]
    public var kind: Kind
    public var output: String

    public init(keys: [String], kind: Kind = .simultaneous, output: String) {
        self.keys = keys
        self.kind = kind
        self.output = output
    }

    /// 形が正しいか．キーの数，キーの名前，出すもの(ChordOutput)を確かめる．前置シフトは，シフトのキーをもう一度打つ組も書ける
    public var isValid: Bool {
        let usesShift = keys.first == ChordLayout.shiftName
        guard (usesShift ? Array(keys.dropFirst()) : keys).allSatisfy(ChordLayout.isValidKeyName) else { return false }
        guard Set(keys).count == keys.count || (kind == .prefix && keys.count == 2) else { return false }
        let counts = switch kind {
        case .simultaneous: 1...ChordLayout.maximumChordKeys
        case .prefix, .sustained: 2...2
        case .held: 2...(usesShift ? 2 : ChordLayout.maximumChordKeys)
        case .mutual, .mutualShift: 2...ChordLayout.maximumChordKeys
        }
        return counts.contains(keys.count) && (!usesShift || kind == .held) && ChordOutput(output) != nil
    }
}

extension ChordRule: CustomStringConvertible, CustomDebugStringConvertible {
    // 配列は利用者の入力方法そのものなので，ログには長さだけを出す
    public var description: String { "ChordRule(keyCount: \(keys.count), outputLength: \(output.count))" }
    public var debugDescription: String { description }
}

/// 同時打鍵の配列．ChordRule の並びから，判定(ChordJudge)が引く形に整える．
/// 形の誤った行は入れず，同じキーの組(シフトは同じシフトと文字)の行は後ろのものを使う
public struct ChordLayout: Sendable, Equatable {
    /// 同時に打つキーの数の上限
    public static let maximumChordKeys = 3
    /// 親指キーに使えるキーの名前
    static let spaceName = "space"
    static let henkanName = "henkan"
    static let muhenkanName = "muhenkan"
    static let specialKeyNames: [String: KeyEvent.Key] = [spaceName: .space, henkanName: .henkan, muhenkanName: .muhenkan]
    /// ¥ のキーの名前
    static let yenName = "¥"
    /// 設定の親指キー(ThumbShiftKeys)の左と右を表す名前．表の行に書き，配列を作るときに設定のキーに置き換える
    public static let leftThumbName = "thumbL"
    public static let rightThumbName = "thumbR"
    /// 連続シフトの行で，Shift を表す名前
    public static let shiftName = "shift"

    /// 同時打鍵(と単打)の行．キーは組(順を問わない)
    let chords: [Set<String>: String]
    /// 前置シフト・連続シフトの行．シフトのキーと文字のキーの組
    let prefixes: [ShiftPair: String]
    let holds: [ShiftPair: String]
    let prefixShifts: Set<String>
    let holdShifts: Set<String>
    /// holdShifts のうち，同時打鍵の連続シフトに使うキー(ChordRule.Kind.sustained)と，そのシフトで出す行のある文字のキー
    let sustainShifts: Set<String>
    let sustainKeys: Set<String>
    /// どれかの同時打鍵の行の，キーの組の一部(その行そのものを含む)と，一部だけ(その行より小さい)
    let partials: Set<Set<String>>
    let strictPartials: Set<Set<String>>
    /// Shift を押しながら打つ行．キーは文字のキー
    let shifted: [String: String]
    /// 相互シフトの配列か(ChordRule.Kind.isMutual の行があるか)．あれば，組の行はすべてキーの重なりで判定する
    let isMutual: Bool
    /// 相互シフトの配列で，連続シフトのキーと一緒に押す組の行．キーはシフトのキーを含む組
    let heldChords: [Set<String>: String]
    /// heldChords の組の一部(その組そのものを含む)と，一部だけ
    private let heldPartials: Set<Set<String>>
    private let strictHeldPartials: Set<Set<String>>
    /// 押し続けているあいだ続く文字のキーにも効くキーの組(ChordRule.Kind.mutualShift)．キーの多い順
    let continuingShifts: [Set<String>]
    /// mutualShift の行のキーの組と，そのうち続くシフトになるキー
    private let continuingParts: [Set<String>: Set<String>]
    /// 行に出てくるキー(文字のキーの刻印と，親指キーの名前)
    public let keyNames: Set<String>
    /// 行に入れた数と，形の誤りなどで入れなかった数
    public let acceptedCount: Int
    public let rejectedCount: Int

    struct ShiftPair: Hashable, Sendable {
        let shift: String
        let key: String
    }

    /// thumbKeys は，行の「thumbL」「thumbR」を置き換える設定の親指キー
    public init(rules: [ChordRule], thumbKeys: ThumbShiftKeys = .muhenkanHenkan) {
        let names = thumbKeys.names
        let rules = rules.map { rule in
            var rule = rule
            rule.keys = rule.keys.map { $0 == Self.leftThumbName ? names.left : $0 == Self.rightThumbName ? names.right : $0 }
            return rule
        }
        var chords: [Set<String>: String] = [:]
        var prefixes: [ShiftPair: String] = [:]
        var holds: [ShiftPair: String] = [:]
        var sustainShifts = Set<String>()
        var sustainKeys = Set<String>()
        var shifted: [String: String] = [:]
        var heldChords: [Set<String>: String] = [:]
        var continuingParts: [Set<String>: Set<String>] = [:]
        for rule in rules where rule.isValid {
            switch rule.kind {
            case .simultaneous, .mutual, .mutualShift:
                chords[Set(rule.keys)] = rule.output
                continuingParts[Set(rule.keys)] = rule.kind == .mutualShift ? Set(rule.keys.dropLast()) : nil
            case .held where rule.keys[0] == Self.shiftName:
                shifted[rule.keys[1]] = rule.output
            case .held where rule.keys.count > 2:
                heldChords[Set(rule.keys)] = rule.output
            case .prefix:
                prefixes[ShiftPair(shift: rule.keys[0], key: rule.keys[1])] = rule.output
            case .held:
                holds[ShiftPair(shift: rule.keys[0], key: rule.keys[1])] = rule.output
            case .sustained:
                holds[ShiftPair(shift: rule.keys[0], key: rule.keys[1])] = rule.output
                sustainShifts.insert(rule.keys[0])
                sustainKeys.insert(rule.keys[1])
            }
        }
        isMutual = rules.contains { $0.isValid && $0.kind.isMutual }
        // 2 つのキーの連続シフトも，組の行として引けるようにする
        if isMutual { for (pair, output) in holds { heldChords[[pair.shift, pair.key]] = output } }
        self.shifted = shifted
        self.heldChords = heldChords
        self.continuingParts = continuingParts
        continuingShifts = Set(continuingParts.values).sorted { ($0.count, $0.sorted().joined()) > ($1.count, $1.sorted().joined()) }
        self.chords = chords
        self.prefixes = prefixes
        self.holds = holds
        self.sustainShifts = sustainShifts
        self.sustainKeys = sustainKeys
        prefixShifts = Set(prefixes.keys.map(\.shift))
        // 前置シフトと連続シフトの両方に使うキーは，連続シフトとして扱う
        holdShifts = Set(holds.keys.map(\.shift))
        (partials, strictPartials) = Self.subsets(of: chords.keys)
        (heldPartials, strictHeldPartials) = Self.subsets(of: heldChords.keys)
        var used = Set(chords.keys.flatMap { $0 })
        for pair in Array(prefixes.keys) + Array(holds.keys) {
            used.insert(pair.shift)
            used.insert(pair.key)
        }
        used.formUnion(heldChords.keys.flatMap { $0 })
        keyNames = used
        acceptedCount = chords.count + prefixes.count + holds.count + shifted.count + heldChords.keys.filter { $0.count > 2 }.count
        rejectedCount = rules.count - acceptedCount
    }

    /// 組の一部(その組そのものを含む)と，一部だけ．組は 3 キーまでなので，すべての部分集合を数える
    private static func subsets(of chords: some Sequence<Set<String>>) -> (all: Set<Set<String>>, strict: Set<Set<String>>) {
        var all = Set<Set<String>>()
        var strict = Set<Set<String>>()
        for chord in chords {
            let keys = Array(chord)
            for mask in 1..<(1 << keys.count) {
                let subset = Set(keys.enumerated().filter { mask & (1 << $0.offset) != 0 }.map(\.element))
                all.insert(subset)
                if subset.count < chord.count { strict.insert(subset) }
            }
        }
        return (all, strict)
    }

    /// 連続シフトのキーを含む組 keys が，連続シフトの行の一部になっているか．strictly なら，もっと長い行の一部か
    func isHeldPartial(_ keys: Set<String>, strictly: Bool) -> Bool {
        (strictly ? strictHeldPartials : heldPartials).contains(keys)
    }

    /// 押し続けているシフトの組 shift が，そのまま効いて keys の行になるか．そのシフトを続けて使う行か，3 つのキーを組にする行
    func continues(_ keys: Set<String>, with shift: Set<String>) -> Bool {
        continuingParts[keys].map { $0 == shift } ?? (keys.count == Self.maximumChordKeys)
    }

    public var isEmpty: Bool { acceptedCount == 0 }

    /// 配列を使うあいだ，入力していないときにも IME が受け取るキー(親指キーなど，文字のキーでないもの)．
    /// macOS の英数・かなは，変換・無変換と同じ位置のキーとして並べる(keyName)
    public var specialKeys: [KeyEvent.Key] {
        var keys: [KeyEvent.Key] = []
        if uses(Self.spaceName) { keys.append(.space) }
        if uses(Self.muhenkanName) { keys += [.muhenkan, .eisu] }
        if uses(Self.henkanName) { keys += [.henkan, .kana] }
        return keys
    }

    /// 行に出てくる文字のキーか
    public func usesCharacterKey(_ label: String) -> Bool {
        Self.specialKeyNames[label] == nil && keyNames.contains(label)
    }

    /// 行に出てくるキーか(名前で)
    public func uses(_ name: String) -> Bool {
        keyNames.contains(name)
    }

    /// 打ったキーの，この配列での名前．行に無いキーは nil．
    /// US 配列のキーボードには「_」(ろ)のキーが無いので，「`」のキーを同じ位置のキーとみなす(KanaLayout と同じ)
    public func name(of event: KeyEvent) -> String? {
        guard let name = Self.keyName(for: event) else { return nil }
        if uses(name) { return name }
        return name == "`" && uses("_") ? "_" : nil
    }

    /// Shift を押しながら打ったキーの出力．行が無ければ nil
    public func shiftedOutput(for event: KeyEvent) -> String? {
        guard event.modifiers == .shift, let name = Self.keyName(for: event) else { return nil }
        return shifted[name] ?? (name == "`" ? shifted["_"] : nil)
    }

    /// 打ったキーの名前．文字のキーは刻印，親指キーに使えるキーは「space」「henkan」「muhenkan」(右の英数・かなは変換・無変換と同じ位置)．
    /// 配列の行に使えないキーは nil
    public static func keyName(for event: KeyEvent) -> String? {
        switch event.key {
        case .character: event.keyLabel
        case .space: spaceName
        case .henkan, .kana: henkanName
        case .muhenkan, .eisu: muhenkanName
        case .yen: yenName
        default: nil
        }
    }

    /// キーの名前として使えるか．親指キーの名前か，¥ のキーか，英大文字・空白・制御文字を除く ASCII の図形文字 1 文字
    public static func isValidKeyName(_ name: String) -> Bool {
        if specialKeyNames[name] != nil || [leftThumbName, rightThumbName, yenName].contains(name) { return true }
        guard name.count == 1, let value = name.unicodeScalars.first?.value else { return false }
        return (0x21...0x7E).contains(value) && !(0x41...0x5A).contains(value)
    }
}
