/// 同時打鍵の配列の 1 行．打つキーの組と，出すかな(文字列)．
///
/// 配列の表の形式(DvorakJ・やまぶき R など)から読み込んだ配列は，この行の並びに直して使う(ChordLayoutFile)．
/// キーはキーの位置を表す名前(ChordLayout.keyName)で書く．JIS キーボードの刻印(「q」「;」「,」など)と，親指キーに使う
/// 「space」「henkan」「muhenkan」
public struct ChordRule: Sendable, Equatable, Hashable, Codable {
    public enum Kind: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
        /// 同時打鍵．keys のキーを，判定時間のあいだに押す(順は問わない)．keys が 1 つなら単打
        case simultaneous
        /// 前置シフト．keys は [シフトのキー，文字のキー]．シフトのキーを先に押して(離してもよい)から，文字のキーを 1 回打つ
        case prefix
        /// 連続シフト．keys は [シフトのキー，文字のキー]．シフトのキーを押しているあいだ，文字のキーを何度打っても出す
        case held
        /// 同時打鍵の連続シフト．keys は [シフトのキー，文字のキー]．連続シフトに加えて，文字のキーを先に押して
        /// 判定時間のうちにシフトのキーを押しても，同じ文字にする(順を問わない)．シフトのキーを押しているあいだは続く文字のキーにも効く
        case sustained
    }

    public var keys: [String]
    public var kind: Kind
    public var output: String

    public init(keys: [String], kind: Kind = .simultaneous, output: String) {
        self.keys = keys
        self.kind = kind
        self.output = output
    }

    /// 形が正しいか．キーの数(同時打鍵は 1〜3，シフトは 2)，キーの名前，出す文字列の長さと文字を確かめる
    public var isValid: Bool {
        guard keys.allSatisfy(ChordLayout.isValidKeyName), Set(keys).count == keys.count else { return false }
        switch kind {
        case .simultaneous: guard (1...ChordLayout.maximumChordKeys).contains(keys.count) else { return false }
        case .prefix, .held, .sustained: guard keys.count == 2 else { return false }
        }
        return (1...DefaultSettings.maximumChordOutputLength).contains(output.count)
            && !output.unicodeScalars.contains { [.control, .format, .unassigned, .privateUse, .surrogate].contains($0.properties.generalCategory) }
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
    static let specialKeyNames: [String: KeyEvent.Key] = ["space": .space, "henkan": .henkan, "muhenkan": .muhenkan]
    /// 設定の親指キー(ThumbShiftKeys)の左と右を表す名前．表の行に書き，配列を作るときに設定のキーに置き換える
    public static let leftThumbName = "thumbL"
    public static let rightThumbName = "thumbR"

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
        for rule in rules where rule.isValid {
            switch rule.kind {
            case .simultaneous:
                chords[Set(rule.keys)] = rule.output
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
        self.chords = chords
        self.prefixes = prefixes
        self.holds = holds
        self.sustainShifts = sustainShifts
        self.sustainKeys = sustainKeys
        prefixShifts = Set(prefixes.keys.map(\.shift))
        // 前置シフトと連続シフトの両方に使うキーは，連続シフトとして扱う
        holdShifts = Set(holds.keys.map(\.shift))
        var partials = Set<Set<String>>()
        var strict = Set<Set<String>>()
        for chord in chords.keys {
            let keys = Array(chord)
            // 3 キーまでなので，すべての部分集合を数える
            for mask in 1..<(1 << keys.count) {
                let subset = Set(keys.enumerated().filter { mask & (1 << $0.offset) != 0 }.map(\.element))
                partials.insert(subset)
                if subset.count < chord.count { strict.insert(subset) }
            }
        }
        self.partials = partials
        strictPartials = strict
        var used = Set(chords.keys.flatMap { $0 })
        for pair in Array(prefixes.keys) + Array(holds.keys) {
            used.insert(pair.shift)
            used.insert(pair.key)
        }
        keyNames = used
        acceptedCount = chords.count + prefixes.count + holds.count
        rejectedCount = rules.count - acceptedCount
    }

    public var isEmpty: Bool { acceptedCount == 0 }

    /// 行に出てくるキー(文字のキーの刻印と，親指キーの名前)
    public let keyNames: Set<String>

    /// 配列を使うあいだ，入力していないときにも IME が受け取るキー(親指キーなど，文字のキーでないもの)．
    /// macOS の英数・かなは，変換・無変換と同じ位置のキーとして並べる(keyName)
    public var specialKeys: [KeyEvent.Key] {
        let names = keyNames
        var keys: [KeyEvent.Key] = []
        if names.contains("space") { keys.append(.space) }
        if names.contains("muhenkan") { keys += [.muhenkan, .eisu] }
        if names.contains("henkan") { keys += [.henkan, .kana] }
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

    /// 打ったキーの名前．文字のキーは刻印，親指キーに使えるキーは「space」「henkan」「muhenkan」(右の英数・かなは変換・無変換と同じ位置)．
    /// 配列の行に使えないキーは nil
    public static func keyName(for event: KeyEvent) -> String? {
        switch event.key {
        case .character: event.keyLabel
        case .space: "space"
        case .henkan, .kana: "henkan"
        case .muhenkan, .eisu: "muhenkan"
        default: nil
        }
    }

    /// キーの名前として使えるか．親指キーの名前か，英大文字・空白・制御文字を除く ASCII の図形文字 1 文字
    public static func isValidKeyName(_ name: String) -> Bool {
        if specialKeyNames[name] != nil || name == leftThumbName || name == rightThumbName { return true }
        guard name.count == 1, let value = name.unicodeScalars.first?.value else { return false }
        return (0x21...0x7E).contains(value) && !(0x41...0x5A).contains(value)
    }
}
