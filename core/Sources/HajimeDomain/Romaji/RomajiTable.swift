/// ローマ字からかなへの表．キーは小文字の英字と記号の並び．
public struct RomajiTable: Sendable {
    /// 打ちかけのローマ字をかなにする決まりの持ち方
    public enum Resolution: Sendable, Equatable {
        /// 促音(子音の重ね打ち)と「n」「nn」の扱いを Composition が持つ．これまでの標準の表
        case legacy
        /// 促音や「ん」も含めて，表の行(入力・出力・次の入力)だけで決める
        case tableDriven
    }

    public let entries: [String: String]
    /// 綴りがかなになったあとに打ちかけとして残す並び(「次の入力」)．「tt」→「っ」のあとの「t」など．無い綴りは載せない
    public let nexts: [String: String]
    public let resolution: Resolution
    /// 形が合わない，または新しいキーを打たずに当たり続けるために表に入れなかった行の数
    public let rejectedRowCount: Int
    /// 標準の綴りどおりには読めない表か．行だけで作った表(RomajiTable(rows:))と AZIK の表．同じキーが標準の綴りとは別のかなに
    /// なるので，打ったキーを標準の綴りとして読み直す機能(英単語の見分けなど)は，この表では働かせない
    public let isCustom: Bool
    /// 出力の濁点(゛)・半濁点(゜)を，前のかなと合わせるか(かなを 1 つずつ打つ配列の表)．ローマ字の表では合わせない
    public internal(set) var combinesMarks = false
    /// どれかのキーの途中になっている並び(「ky」「ts」など)
    let prefixes: Set<String>
    let longestKey: Int

    public init(entries: [String: String]) {
        self.init(entries: entries, nexts: [:], resolution: .legacy, rejectedRowCount: 0, isCustom: false)
    }

    /// 行だけで作る表．標準の綴りは入らない．同じ入力の行は後ろのものを使う
    public init(rows: [RomajiRule]) {
        self = RomajiTable.tableDriven(base: [], rows: rows, isValid: \.isValidRow, isCustom: true)
    }

    /// 設定で選んだ表．標準(standard)は，標準の表に利用者が足した綴り(additions)を重ねる．
    /// ほかの同梱の表(AZIK・月配列など)は，それぞれの表に additions を重ねる．
    /// カスタム(custom)は rows だけで作り，additions は使わない．使える行が 1 つも無ければ標準の表にする(何も打てなくなるため)
    public static func selected(_ choice: RomajiTableChoice, rows: [RomajiRule], additions: [RomajiRule]) -> RomajiTable {
        switch choice {
        case .standard:
            return standard(adding: additions)
        case .azik:
            return azik(adding: additions)
        case .tsuki:
            return tsuki(adding: additions)
        case .act:
            return act(adding: additions)
        case .dvorakJP:
            return dvorakJP(adding: additions)
        case .gACT10:
            return gACT10(adding: additions)
        case .sky:
            return sky(adding: additions)
        case .custom:
            let table = RomajiTable(rows: rows)
            return table.entries.isEmpty ? standard(adding: additions) : table
        }
    }

    private init(entries: [String: String], nexts: [String: String], resolution: Resolution, rejectedRowCount: Int, isCustom: Bool) {
        self.entries = entries
        self.nexts = nexts
        self.resolution = resolution
        self.rejectedRowCount = rejectedRowCount
        self.isCustom = isCustom
        var prefixes = Set<String>()
        for key in entries.keys {
            var prefix = ""
            for character in key.dropLast() {
                prefix.append(character)
                prefixes.insert(prefix)
            }
        }
        self.prefixes = prefixes
        self.longestKey = entries.keys.map(\.count).max() ?? 0
    }

    /// 標準の表に，利用者が足した綴りを重ねた表．同じ綴りは利用者のものを使う．
    /// 「次の入力」を持つ綴りが 1 つでもあれば，表だけで決める表(tableDriven)にする．
    /// そのときは Composition が持っている促音と「ん」の扱いを行として足し，標準の綴りの読みが変わらないようにする
    public static func standard(adding rules: [RomajiRule]) -> RomajiTable {
        guard !rules.isEmpty else { return .standard }
        guard rules.contains(where: { $0.isValid && !$0.next.isEmpty }) else {
            var entries = RomajiTable.standard.entries
            for rule in rules where rule.isValid { entries[rule.keys] = rule.kana }
            return RomajiTable(entries: entries)
        }
        let base = RomajiTable.standard.entries.map { RomajiRule(keys: $0.key, kana: $0.value) } + standardResolutionRows
        return tableDriven(base: base, rows: rules, isValid: \.isValid, isCustom: false)
    }

    /// base(確かめ済みの行)に rows を重ねた，表だけで決める表．形が合わない行と，当たり続ける行は入れずに数える
    static func tableDriven(base: [RomajiRule], rows: [RomajiRule], isValid: (RomajiRule) -> Bool, isCustom: Bool) -> RomajiTable {
        var accepted = reachable(rows.filter(isValid), base: base)
        var rejected = rows.count - accepted.count
        while true {
            var entries: [String: String] = [:]
            var nexts: [String: String] = [:]
            for row in base + accepted {
                entries[row.keys] = row.kana
                nexts[row.keys] = row.next.isEmpty ? nil : row.next
            }
            let longestKey = entries.keys.map(\.count).max() ?? 0
            let looping = Set(nexts.filter { !terminates(from: $0.value, entries: entries, nexts: nexts, longestKey: longestKey) }.keys)
            // 当たり続ける行を外すと，同じ入力の前の行が戻ったり，長い綴りに隠れていた行が当たるようになったりするので，確かめ直す
            var kept = accepted.enumerated().filter { index, row in
                !looping.contains(row.keys) || accepted[(index + 1)...].contains { $0.keys == row.keys }
            }.map(\.element)
            // base の行だけが当たり続けるように見えるときも，原因は重ねた行の「次の入力」にある(base だけなら終わる)ので，後ろから外す
            if !looping.isEmpty, kept.count == accepted.count, let last = kept.lastIndex(where: { !$0.next.isEmpty }) {
                kept.remove(at: last)
            }
            guard kept.count < accepted.count else {
                return RomajiTable(entries: entries, nexts: nexts, resolution: .tableDriven, rejectedRowCount: rejected, isCustom: isCustom)
            }
            rejected += accepted.count - kept.count
            accepted = kept
        }
    }

    /// 打つと当たりうる行だけを残す．日本語などで始まる入力は，キーボードからは打てず，どれかの行の「次の入力」の続きとしてだけ当たる．
    /// 当たらない行を入れると，入力と出力の列が逆のファイルを取り込んだときに，何も打てない表になる
    private static func reachable(_ rows: [RomajiRule], base: [RomajiRule]) -> [RomajiRule] {
        guard rows.contains(where: { $0.keys.first?.isASCII == false }) else { return rows }
        let nexts = Set((base + rows).map(\.next).filter { !$0.isEmpty })
        let heads = Set(nexts.flatMap { next in next.indices.map { String(next[...$0]) } })
        return rows.filter { row in
            row.keys.first?.isASCII == true || heads.contains(row.keys) || row.keys.indices.contains { nexts.contains(String(row.keys[...$0])) }
        }
    }

    /// start を打ちかけにして打ち切ったとき，新しいキーが無いままの解決が上限の回数までに終わるか．
    ///
    /// 終わらない解決があれば，その中でいちばん深くまで読んだ行の「次の入力」だけから始めても終わらない
    /// (それより後ろは読まれないので，後ろを除いても同じ行が同じ順に当たる)．
    /// だから，すべての行の「次の入力」で確かめれば，どの打ちかけでも解決は終わる
    private static func terminates(from start: String, entries: [String: String], nexts: [String: String], longestKey: Int) -> Bool {
        var remaining = start
        var steps = 0
        while !remaining.isEmpty {
            guard steps < DefaultSettings.maximumRomajiNextChainSteps else { return false }
            steps += 1
            if let match = longestMatch(atHeadOf: remaining, in: entries, longestKey: longestKey, excludingWhole: false) {
                remaining = (nexts[String(remaining.prefix(match.length))] ?? "") + remaining.dropFirst(match.length)
            } else {
                remaining.removeFirst()
            }
        }
        return true
    }

    private static func longestMatch(atHeadOf sequence: String, in entries: [String: String], longestKey: Int,
                                     excludingWhole: Bool) -> (length: Int, output: String)? {
        let limit = min(longestKey, excludingWhole ? sequence.count - 1 : sequence.count)
        guard limit >= 1 else { return nil }
        for length in stride(from: limit, through: 1, by: -1) {
            if let output = entries[String(sequence.prefix(length))] { return (length, output) }
        }
        return nil
    }

    func isPrefix(_ sequence: String) -> Bool {
        prefixes.contains(sequence)
    }

    /// sequence が，どれかの行の入力そのものか，その途中か
    func startsEntry(_ sequence: String) -> Bool {
        entries[sequence] != nil || prefixes.contains(sequence)
    }

    /// sequence の頭に当たる綴りのうち，いちばん長いものの長さとかな．excludingWhole なら sequence 全体に当たる綴りは除く
    func longestMatch(atHeadOf sequence: String, excludingWhole: Bool) -> (length: Int, output: String)? {
        Self.longestMatch(atHeadOf: sequence, in: entries, longestKey: longestKey, excludingWhole: excludingWhole)
    }

    /// 子音を続けて打つと促音になる表か(「ww」→「っ」と，次の綴りの頭の「w」)．「ww」に別の読みがある表では false
    func doublesConsonant(_ consonant: Character) -> Bool {
        let doubled = "\(consonant)\(consonant)"
        guard !isPrefix(doubled) else { return false }
        return switch resolution {
        case .legacy: entries[doubled] == nil
        case .tableDriven: entries[doubled] == "っ" && nexts[doubled] == String(consonant)
        }
    }

    /// 打ちかけを，続きを待たずに打ち切ったときの読み(tableDriven の表で使う)．頭からいちばん長い綴りを当て，
    /// どの綴りにも当たらない文字はそのまま残す．isWhollyRead は，そのまま残した文字が無いか
    /// 続けて打った同じ子音(「www」「10mm」)の打ちかけは，促音にせず打ったとおりに残す(Composition.resolveRepeatedConsonant)
    func finalized(_ pending: String) -> (reading: String, isWhollyRead: Bool) {
        if let first = pending.first, pending.dropFirst().first == first, doublesConsonant(first) { return (pending, false) }
        var remaining = pending
        var reading = ""
        var isWhollyRead = true
        while !remaining.isEmpty {
            if let match = longestMatch(atHeadOf: remaining, excludingWhole: false) {
                reading += match.output
                remaining = (nexts[String(remaining.prefix(match.length))] ?? "") + remaining.dropFirst(match.length)
            } else {
                reading.append(remaining.removeFirst())
                isWhollyRead = false
            }
        }
        return (reading, isWhollyRead)
    }
}

/// 使うローマ字の表(設定)．値は設定のファイルに書く名前．あとから用意した表(プリセット)を case として足せる
public enum RomajiTableChoice: String, Sendable, Equatable, Codable, CaseIterable {
    /// 標準の表に，利用者が足した綴り(Settings.customRomaji)を重ねる
    case standard
    /// 拡張ローマ字入力「AZIK」の表(RomajiTable.azik)に，利用者が足した綴りを重ねる
    case azik
    /// Dvorak の上の AZIK「ACT」の表(RomajiTable.act)に，利用者が足した綴りを重ねる
    case act
    /// Dvorak の上の拡張ローマ字「DvorakJP」の表(RomajiTable.dvorakJP)に，利用者が足した綴りを重ねる
    case dvorakJP
    /// ACT を QWERTY で使えるようにした「gACT10」の表(RomajiTable.gACT10)に，利用者が足した綴りを重ねる
    case gACT10
    /// 「SKY 配列」の表(RomajiTable.sky)に，利用者が足した綴りを重ねる
    case sky
    /// かなの配列「月配列 2-263 式」の表(RomajiTable.tsuki)に，利用者が足した綴りを重ねる
    case tsuki
    /// 利用者が取り込んだ表(Settings.romajiTableRows)だけを使う
    case custom

    /// この表が前提にする英字のキー配列．キー配列を「システムの設定」のままにしているときに使う(Settings.typingLayout)
    public var assumedLayout: KeyboardLayout? {
        switch self {
        case .act, .dvorakJP: .dvorak
        case .standard, .azik, .gACT10, .sky, .tsuki, .custom: nil
        }
    }
}

/// ローマ字の表の 1 行．利用者が足したローマ字の綴り(「wyi」→「ゐ」など)と，取り込んだ表の行に使う．
/// next は，かなになったあとに打ちかけとして残す並び(「次の入力」)．無ければ空
public struct RomajiRule: Sendable, Equatable, Hashable {
    public var keys: String
    public var kana: String
    public var next: String

    public init(keys: String, kana: String, next: String = "") {
        self.keys = keys
        self.kana = kana
        self.next = next
    }

    /// 「次の入力」が無い綴りは，英小文字・「-」・「'」の 1〜4 文字で，かなは 1〜6 文字．
    /// 「次の入力」がある綴りは，表の行の形(isValidRow)
    public var isValid: Bool {
        guard next.isEmpty else { return isValidRow }
        return (1...DefaultSettings.maximumRomajiKeysLength).contains(keys.count)
            && keys.allSatisfy { ($0.isASCII && $0.isLowercase && $0.isLetter) || $0 == "-" || $0 == "'" }
            && (1...DefaultSettings.maximumRomajiKanaLength).contains(kana.count)
    }

    /// 表の行の形．入力と「次の入力」は英大文字を除く ASCII の図形文字(数字と記号も使える)か，日本語などの文字で，
    /// 長さは DefaultSettings の上限まで．出力は空でもよいが，出力と「次の入力」の両方を空にはできない
    public var isValidRow: Bool {
        (1...DefaultSettings.maximumRomajiInputLength).contains(keys.count) && keys.allSatisfy(Self.isRowKey)
            && kana.count <= DefaultSettings.maximumRomajiOutputLength
            && next.count <= DefaultSettings.maximumRomajiNextLength && next.allSatisfy(Self.isRowKey)
            && !(kana.isEmpty && next.isEmpty)
    }

    /// 英大文字(打つときに小文字にそろえる)・空白・制御文字を除く文字か．
    /// 日本語も使えるのは，打ちかけを日本語で見せる表のため(「k」→ 次の入力「か行」，「か行a」→「か」)
    private static func isRowKey(_ character: Character) -> Bool {
        if let value = character.asciiValue { return (0x21...0x7E).contains(value) && !(0x41...0x5A).contains(value) }
        return !character.isWhitespace && !character.unicodeScalars.contains {
            [.control, .format, .unassigned, .privateUse, .surrogate].contains($0.properties.generalCategory)
        }
    }
}

extension RomajiRule: Codable {
    private enum CodingKeys: String, CodingKey {
        case keys, kana, next
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        keys = try container.decode(String.self, forKey: .keys)
        kana = try container.decode(String.self, forKey: .kana)
        // 「次の入力」ができる前に保存した設定には無い
        next = try container.decodeIfPresent(String.self, forKey: .next) ?? ""
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(keys, forKey: .keys)
        try container.encode(kana, forKey: .kana)
        // 無いときは書かない．これまでの設定のファイルと同じ形のままにする
        if !next.isEmpty { try container.encode(next, forKey: .next) }
    }
}

extension RomajiRule: CustomStringConvertible, CustomDebugStringConvertible {
    // 利用者が足した綴りは設定の中身なので，ログには長さだけを出す
    public var description: String { "RomajiRule(keysLength: \(keys.count), kanaLength: \(kana.count), nextLength: \(next.count))" }
    public var debugDescription: String { description }
}

extension RomajiTable: CustomStringConvertible, CustomDebugStringConvertible {
    // 利用者が足した綴りを含むので，ログには件数だけを出す
    public var description: String { "RomajiTable(entries: \(entries.count), rejected: \(rejectedRowCount))" }
    public var debugDescription: String { description }
}

extension RomajiTable {
    /// ローマ字(英小文字)の並び全体を，この表でかなにする．途中で終わる並び・表に無い並びは nil
    public func kana(fromRomaji romaji: String) -> String? {
        var rest = Substring(romaji)
        var kana = ""
        while !rest.isEmpty {
            // 「nn」と「n」は標準の表に無い(促音と「ん」は変換のときに決める)ので，「nn」だけは「ん」にする
            if rest.hasPrefix("nn") {
                kana += "ん"
                rest = rest.dropFirst(2)
                continue
            }
            guard let match = longestMatch(atHeadOf: String(rest), excludingWhole: false) else { return nil }
            kana += match.output
            rest = rest.dropFirst(match.length)
        }
        return kana.isEmpty ? nil : kana
    }
}
