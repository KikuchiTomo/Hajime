/// 組み立て中の読み．ローマ字をかなに直しながら，打ったキーの並びも覚えておく．
///
/// - `kana`: かなに直し終わった部分(記号や数字も含む)
/// - `pending`: まだかなにならないローマ字(「ky」など)
/// - `rawKeys`: 打ったキーをそのまま並べたもの．タイプミスの補正と英数の候補に使う．
///   途中を消すなどして，打ったキーと読みが対応しなくなったら nil にする
public struct Composition: Sendable, Equatable {
    public private(set) var kana: String = ""
    public private(set) var pending: String = ""
    public private(set) var rawKeys: String? = ""
    /// ローマ字として読めない並びがあり，英字のまま残したか(「py」+「t」など)．R-02 の判定に使う
    public private(set) var containsInvalidRomaji = false
    /// 読みの区切り．ローマ字が残っていない時点ごとに，打ったキーの数とかなの文字数を記録する．
    /// 文の途中に打った英単語(「このばーじょんの」+「python」)を見つけるために使う(R-02)
    public private(set) var boundaries: [Boundary] = [Boundary(rawCount: 0, kanaCount: 0)]
    /// 確定させた英単語の終わり(かなの文字数)．ここより前は英単語を探さない．
    /// 確定させた英単語そのものを「読めない並び」と数えて，後ろの日本語まで補正しないため
    private var frozenKanaEnd = 0
    /// 英字として入れた部分(確定させた英単語と，Shift で打った大文字・数字)の終わり(かなの文字数)．
    /// ローマ字として読めずに残った英字(打ち間違い)は含めない
    private var englishKanaEnd = 0
    /// 打ったとおりの綴りで確定させた英単語(「demo」「git」)．英単語にしたあとも，打ったキーをローマ字として読んだ日本語の候補を
    /// 選べるようにするため(「demo」→ でも，「met」+「やく」→ めちゃく)．綴りを直した英単語(「pthon」→「python」)は入れない
    private var frozenWords: [FrozenWord] = []
    /// 綴りを直して確定させた英単語(「pthon」→「python」)．打ったキーの数と語の文字数が違うことがある
    private var correctedWords: [CorrectedWord] = []
    /// 綴りを直して確定させた英単語(「pthon」→「python」)のうち，キーを最も多く変えた数．無ければ nil．
    /// 日本語の打ち間違いの見直しは，これより多くキーを変える直しで英単語を消さない
    public private(set) var correctedWordKeyEdits: Int?
    /// 最後のキーで，前の打ちかけのローマ字が綴りにならずにかなや英字になった分(「s」+「k」の s，「t」+「t」の っ)．
    /// そのキーを消したら，打ちかけに戻す
    private var resolvedByLastKey: Reopenable?

    private struct Reopenable: Sendable, Equatable {
        var kana: String
        var keys: String
        /// 打ちかけが空になるのを待たず，消したらすぐ keys を打ちかけに戻すか．
        /// 打ったキーに無い「次の入力」が打ちかけに入ったとき(表だけで決める表)に使う
        var restoresPending = false
    }

    /// 打ちかけの頭のうち，打ったキーに無い文字の数．表の行の「次の入力」が，その行の入力の末尾と違うときに入る
    /// (表だけで決める表でだけ使う)．これがあるあいだは，打ちかけの文字数から打ったキーの位置を求められない
    private var syntheticPendingCount = 0

    /// ローマ字にせずそのまま入れた文字(Shift で打った大文字・数字・記号)．rawIndex は打ったキーの位置，text は読みに入れた文字．
    /// 打ったキーから読みを組み立て直すとき(英単語にした語を打ったままに戻すとき)に，同じ文字を入れ直すため
    private var literals: [Literal] = []
    /// 読みに入れた記号(「、」「。」「「」)の範囲．英単語は記号をまたがないので，記号で分けた部分ごとに探す
    private var symbols: [Region] = []

    private struct Literal: Sendable, Equatable {
        var rawIndex: Int
        var text: String
        /// 英字の名前の一部とみなして置き換えた文字(「Mac・Windows」の「・」→「/」)．置き換えていなければ nil．
        /// 打ったままの読みに戻すときは text を入れる
        var joined: String?
    }

    /// 打ったキーと読みの，対応する範囲
    public struct Region: Sendable, Equatable {
        public var start: Boundary
        public var end: Boundary
    }

    /// 確定させた英単語 1 つ．kanaStart は読みの中で英単語が始まる位置，rawStart は打ったキーの中で英単語が始まる位置．
    /// romajiReading は英単語のキーだけをローマ字として読んだかな．綴りの途中で終わる英単語(「met」+「yaku」の met)は読めないので nil
    private struct FrozenWord: Sendable, Equatable {
        var kanaStart: Int
        var rawStart: Int
        var word: String
        var romajiReading: String?
        var evidence: EnglishEvidence

        var kanaEnd: Int { kanaStart + word.count }

        func shifted(rawBy raw: Int, kanaBy kana: Int) -> FrozenWord {
            FrozenWord(kanaStart: kanaStart + kana, rawStart: rawStart + raw, word: word, romajiReading: romajiReading, evidence: evidence)
        }
    }

    private struct CorrectedWord: Sendable, Equatable {
        var kanaStart: Int
        var keys: Range<Int>
        var word: String

        var kanaEnd: Int { kanaStart + word.count }

        func shifted(rawBy raw: Int, kanaBy kana: Int) -> CorrectedWord {
            CorrectedWord(kanaStart: kanaStart + kana, keys: keys.lowerBound + raw..<keys.upperBound + raw, word: word)
        }
    }

    public struct Boundary: Sendable, Equatable {
        public var rawCount: Int
        public var kanaCount: Int

        public init(rawCount: Int, kanaCount: Int) {
            self.rawCount = rawCount
            self.kanaCount = kanaCount
        }
    }

    /// 区切りから末尾までの部分．keys はその部分で打ったキー，rawStart と kanaStart はその部分の始まりの位置
    public struct Tail: Sendable, Equatable {
        public var keys: String
        public var rawStart: Int
        public var kanaStart: Int
        /// その部分にローマ字として読めない並びがあるか
        public var containsInvalidRomaji: Bool
        /// その部分がローマ字として読めない文字(「python」の「p」)で始まるか
        public var startsWithUnconvertible: Bool
        /// その部分が，英単語を探してよい範囲の先頭(読みの先頭か，確定させた英単語か記号の直後)から始まるか
        public var startsFreeRegion: Bool
    }

    private let table: RomajiTable

    public init(table: RomajiTable = .standard, symbolSequences: SymbolSequenceSet = .standard) {
        self.table = table
        self.symbolSequences = symbolSequences
    }

    /// 続けて打った記号をまとめる決まり(「->」→「→」)
    private let symbolSequences: SymbolSequenceSet

    public var isEmpty: Bool { kana.isEmpty && pending.isEmpty }

    /// 画面に出す読み．まだかなにならないローマ字もそのまま見せる
    public var displayReading: String { kana + pending }

    /// 変換エンジンに渡す読み．末尾の「n」は「ん」として扱う
    public var conversionReading: String { kana + finalizedPending }

    /// 読みが決まっているか．打ちかけのローマ字が無いか，あっても打ち切ればすべてかなになる(末尾の「n」)．
    /// 打ちかけの子音(「ky」)が残っているあいだは false
    public var isSettled: Bool {
        switch table.resolution {
        case .legacy: pending.isEmpty || pending == "n"
        case .tableDriven: pending.isEmpty || table.finalized(pending).isWhollyRead
        }
    }

    /// 打ちかけのローマ字が，読みの続き(rest)の頭のかなになりうるか(「s」は「さ」「し」…で始まる続きとは矛盾しない)．
    /// 打ちかけが無ければ true．ローマ字として読めない打ちかけ(日本語で見せている「か行」など)は false
    public func pendingCanContinue(into rest: String) -> Bool {
        guard !pending.isEmpty else { return true }
        guard !rest.isEmpty, pending.allSatisfy(\.isASCII) else { return false }
        // これまでの標準の表では，子音の重ね打ち(「s」+「s」)の促音を Composition が持つ
        if table.resolution == .legacy, pending.count == 1, rest.first == "っ",
           let letter = pending.first, letter.isLetter, !"aiueon".contains(letter) { return true }
        return table.entries.contains { key, output in
            key.hasPrefix(pending) && (rest.hasPrefix(output) || output.hasPrefix(rest))
        }
    }

    /// 打ちかけのローマ字を捨てる(予測を選んで読みを補うとき，その子音を使ったものとして扱う)
    public mutating func discardPending() {
        guard !pending.isEmpty else { return }
        pending = ""
        syntheticPendingCount = 0
        resolvedByLastKey = nil
        dropRawKeys()
    }

    /// 行だけで作ったローマ字の表(RomajiTable.isCustom)で組み立てているか
    public var usesCustomRomajiTable: Bool { table.isCustom }

    /// 表だけで決める表で，character(数字や記号)をローマ字の続きとして読むか．打ちかけに character を続けた並びか，
    /// character だけの並びが，どれかの行の入力かその途中になるときに読む．
    /// character だけでも見るのは，打ちかけ(「n」)が続きにならないときも，その行(「;」→「っ」)を使えるようにするため
    /// (打ちかけは表で打ち切られ，character から次の綴りが始まる)．これまでの標準の表(legacy)では常に false
    public func readsAsRomajiByTable(_ character: Character) -> Bool {
        guard table.resolution == .tableDriven else { return false }
        let key = character.lowercased()
        return table.startsEntry(pending + key) || table.startsEntry(key)
    }

    /// 打ちかけを打ち切ったときの読み
    private var finalizedPending: String {
        switch table.resolution {
        case .legacy: Self.finalize(pending)
        case .tableDriven: table.finalized(pending).reading
        }
    }

    /// 変換エンジンに渡す読みの，確定させた英単語をローマ字として読んだかなに置き換えたもの(「demo」+「は」→「でもは」)．
    /// 英単語が綴りの途中で終わるとき(「met」+「やくちゃ」)は，後ろのかなも合わせて読み直す(「めちゃくちゃ」)．
    /// ローマ字としても読める英単語が無ければ nil
    public var conversionReadingWithFrozenWordsAsKana: String? {
        let words = frozenWordsAsKana
        guard !words.isEmpty else { return nil }
        var characters = Array(conversionReading)
        for word in words.reversed() { characters.replaceSubrange(word.range, with: Array(word.reading)) }
        return String(characters)
    }

    /// 確定させた英単語のうち，打ったキーをローマ字として読めるものの，読みの中の範囲(後ろのかなも合わせて読んだときは，そこまで)と，読んだかな．前から順に
    public var frozenWordsAsKana: [(range: Range<Int>, reading: String)] {
        let count = conversionReading.count
        var result: [(range: Range<Int>, reading: String)] = []
        for (index, word) in frozenWords.enumerated() where word.kanaEnd <= count {
            if let reading = word.romajiReading {
                result.append((word.kanaStart..<word.kanaEnd, reading))
            } else {
                // 後ろのかなの区切りを近いものから試し，英単語から区切りまでのキーが読めたところまでを置き換える．次の英単語は越えない
                let limit = frozenWords.indices.contains(index + 1) ? frozenWords[index + 1].kanaStart : count
                let ends = (boundaries.map(\.kanaCount) + [count]).filter { $0 > word.kanaEnd && $0 <= limit }.sorted()
                for end in ends {
                    guard let reading = romajiReading(ofReading: word.kanaStart..<end) else { continue }
                    result.append((word.kanaStart..<end, reading))
                    break
                }
            }
        }
        return result
    }

    /// 読みの range の部分を打ったキーを，ローマ字として読み直したかな(「met」+「やくちゃ」→「めちゃくちゃ」，「me」→「め」)．
    /// 英単語にした語を，文節の区切りを変えたあとも日本語として変換し直せるようにするために使う．
    /// range が確定させた英単語にかからない・range の端がキーの区切りに合わない・ローマ字として読めないときは nil
    public func romajiReading(ofReading range: Range<Int>) -> String? {
        guard let rawKeys, !range.isEmpty,
            frozenWords.contains(where: { $0.kanaStart < range.upperBound && range.lowerBound < $0.kanaEnd }),
            let lower = rawIndex(atReading: range.lowerBound), let upper = rawIndex(atReading: range.upperBound),
            lower < upper, upper <= rawKeys.count else { return nil }
        let keys = Array(rawKeys)[lower..<upper]
        guard keys.allSatisfy({ ($0.isASCII && $0.isLetter && $0.isLowercase) || $0 == "-" }) else { return nil }
        return Self.romajiReading(of: String(keys), table: table)
    }

    /// 読みの index 文字目が，打ったキーの何番目に当たるか．確定させた英単語の中は 1 文字が 1 キー，ほかはかなの区切りだけが対応する
    private func rawIndex(atReading index: Int) -> Int? {
        if let word = frozenWords.first(where: { $0.kanaStart <= index && index <= $0.kanaEnd }) {
            return word.rawStart + (index - word.kanaStart)
        }
        if index == kana.count + finalizedPending.count { return rawKeys?.count }
        return boundaries.first { $0.kanaCount == index }?.rawCount
    }

    /// キーの並びをローマ字として読んだかな．読めない並び(「git」の t)があれば nil
    private static func romajiReading(of keys: String, table: RomajiTable) -> String? {
        var composition = Composition(table: table)
        for key in keys { composition.insertRomaji(key) }
        guard !composition.containsInvalidRomaji, composition.isSettled else { return nil }
        let reading = composition.conversionReading
        return reading.isEmpty ? nil : reading
    }

    // MARK: - 入力

    /// ローマ字として組み立てる文字(英字の小文字・「-」・「'」)を足す
    public mutating func insertRomaji(_ character: Character) {
        if table.resolution == .tableDriven {
            insertRomajiByTable(character)
            return
        }
        rawKeys?.append(character)
        let lowered = Character(character.lowercased())
        // 「nn」は必ず「ん」にする．次の文字と組ませない(標準のローマ字の決まり)．
        // 「kannei」は「かんえい」，「honnya」は「ほんや」，「konnnitiha」は「こんにちは」になり，「おんな」は「onnna」と打つ．
        // 前後の文から「ん+な行」に読み替えることはしない．その読みは打ち間違いの見直しが示すだけにする(ReadingCorrectionRule)
        if pending == "n" && lowered == "n" {
            kana.append("ん")
            pending = ""
            resolvedByLastKey = nil
            recordBoundary()
            return
        }
        pending.append(lowered)
        let keys = pending
        let kanaCount = kana.count
        resolvePending()
        resolvedByLastKey = !pending.isEmpty && kana.count > kanaCount
            ? Reopenable(kana: String(kana.dropFirst(kanaCount)), keys: String(keys.dropLast(pending.count))) : nil
        if let start = mergeSymbolSequence() { recordSymbol(from: start) }
        if pending.isEmpty { recordBoundary() }
    }

    /// 続けて打った記号を 1 つにまとめる(「ー＞」→「→」)．規則は SymbolSequenceSet
    /// - Returns: まとめた記号の始まり．まとめなかったら nil
    @discardableResult
    private mutating func mergeSymbolSequence() -> Boundary? {
        guard pending.isEmpty, let match = symbolSequences.match(suffixOf: kana) else { return nil }
        kana.removeLast(match.length)
        kana.append(match.symbol)
        // まとめた記号の途中を指す記録は使えないので外す
        boundaries = boundaries.filter { $0.kanaCount < kana.count }
        frozenKanaEnd = min(frozenKanaEnd, kana.count)
        englishKanaEnd = min(englishKanaEnd, kana.count)
        frozenWords = frozenWords.filter { $0.kanaEnd <= kana.count }
        correctedWords = correctedWords.filter { $0.kanaEnd <= kana.count }
        symbols = symbols.filter { $0.end.kanaCount < kana.count }
        return boundaries.last
    }

    /// 記号を足したあとに，その範囲を覚える．start は記号の始まり
    private mutating func recordSymbol(from start: Boundary) {
        guard let rawKeys else { return }
        symbols.append(Region(start: start, end: Boundary(rawCount: rawKeys.count, kanaCount: kana.count)))
    }

    /// 読みのうち，英単語として確定させた部分の終わり
    public var frozenReadingEnd: Int { min(frozenKanaEnd, kana.count) }

    /// これから英単語を探す部分の始まり(かなの文字数)．確定させた英単語と，最後の記号より後ろ
    public var englishSearchStart: Int { max(frozenReadingEnd, min(symbols.last?.end.kanaCount ?? 0, kana.count)) }

    /// 最後の記号より後ろの始まり．記号が無ければ読みの先頭
    public var lastRegionStart: Boundary { symbols.last?.end ?? Boundary(rawCount: 0, kanaCount: 0) }

    /// 記号を含むか(打ったキーと読みが対応しているあいだだけ分かる)
    public var containsSymbols: Bool { !symbols.isEmpty }

    /// 記号で終わる部分(最後の記号より前を，記号で分けたもの)．何も打っていない部分は除く
    public var finishedRegions: [Region] {
        guard rawKeys != nil else { return [] }
        var regions: [Region] = []
        var start = Boundary(rawCount: 0, kanaCount: 0)
        for symbol in symbols {
            if symbol.start.rawCount > start.rawCount { regions.append(Region(start: start, end: symbol.start)) }
            start = symbol.end
        }
        return regions
    }

    /// 最後の記号より後ろだけを取り出したもの(打ちかけのローマ字も含む)．打ったキーと読みが対応していなければ nil
    public func extractingLastRegion() -> Composition? {
        guard let rawKeys else { return nil }
        var part = extracting(Region(start: lastRegionStart, end: Boundary(rawCount: rawKeys.count, kanaCount: kana.count)))
        part.pending = pending
        return part
    }

    /// 読みの region の部分だけを取り出したもの．その部分だけを打ったときと同じに，英単語を見分けるのに使う
    public func extracting(_ region: Region) -> Composition {
        var part = truncated(to: region.end)
        let raw = region.start.rawCount, kanaStart = region.start.kanaCount
        part.kana = String(part.kana.dropFirst(kanaStart))
        part.rawKeys = part.rawKeys.map { String($0.dropFirst(raw)) }
        part.boundaries = part.boundaries.filter { $0.rawCount >= raw && $0.kanaCount >= kanaStart }
            .map { Boundary(rawCount: $0.rawCount - raw, kanaCount: $0.kanaCount - kanaStart) }
        if part.boundaries.first != Boundary(rawCount: 0, kanaCount: 0) { part.boundaries.insert(Boundary(rawCount: 0, kanaCount: 0), at: 0) }
        // 確定させた英単語の終わりが region より後ろにあれば，region の中の英単語の終わりにする
        let frozenEnd = frozenKanaEnd <= region.end.kanaCount ? frozenKanaEnd
            : (part.frozenWords.map(\.kanaEnd) + part.correctedWords.map(\.kanaEnd)).max() ?? 0
        part.frozenKanaEnd = max(0, frozenEnd - kanaStart)
        part.englishKanaEnd = max(0, min(part.englishKanaEnd, region.end.kanaCount) - kanaStart)
        part.frozenWords = part.frozenWords.filter { $0.kanaStart >= kanaStart }.map { $0.shifted(rawBy: -raw, kanaBy: -kanaStart) }
        part.correctedWords = part.correctedWords.filter { $0.kanaStart >= kanaStart }.map { $0.shifted(rawBy: -raw, kanaBy: -kanaStart) }
        part.literals = part.literals.filter { $0.rawIndex >= raw }.map { Literal(rawIndex: $0.rawIndex - raw, text: $0.text, joined: $0.joined) }
        part.symbols = []
        return part
    }

    /// 読みの region の部分を，英単語を確定させた part(extracting で取り出したものを変えたもの)に置き換える．打ったキーは変わらない．
    /// - Returns: 後ろの読みがずれた文字数
    @discardableResult
    public mutating func replace(_ region: Region, with part: Composition) -> Int {
        let reading = part.conversionReading
        let shift = reading.count - (region.end.kanaCount - region.start.kanaCount)
        let raw = region.start.rawCount, kanaStart = region.start.kanaCount
        func moved(_ boundary: Boundary) -> Boundary { Boundary(rawCount: boundary.rawCount, kanaCount: boundary.kanaCount + shift) }
        kana = String(kana.prefix(kanaStart)) + reading + String(kana.dropFirst(region.end.kanaCount))
        let before = boundaries.filter { $0.rawCount < raw }
        let after = boundaries.filter { $0.rawCount > region.end.rawCount }.map(moved)
        let inside = part.boundaries.map { Boundary(rawCount: $0.rawCount + raw, kanaCount: $0.kanaCount + kanaStart) }
        boundaries = before + inside + after
        frozenWords = frozenWords.filter { $0.kanaEnd <= kanaStart }
            + part.frozenWords.map { $0.shifted(rawBy: raw, kanaBy: kanaStart) }
            + frozenWords.filter { $0.kanaStart >= region.end.kanaCount }.map { $0.shifted(rawBy: 0, kanaBy: shift) }
        correctedWords = correctedWords.filter { $0.kanaEnd <= kanaStart }
            + part.correctedWords.map { $0.shifted(rawBy: raw, kanaBy: kanaStart) }
            + correctedWords.filter { $0.kanaStart >= region.end.kanaCount }.map { $0.shifted(rawBy: 0, kanaBy: shift) }
        frozenKanaEnd = frozenKanaEnd >= region.end.kanaCount ? frozenKanaEnd + shift : max(frozenKanaEnd, part.frozenKanaEnd > 0 ? part.frozenKanaEnd + kanaStart : 0)
        englishKanaEnd = englishKanaEnd >= region.end.kanaCount ? englishKanaEnd + shift : max(englishKanaEnd, part.englishKanaEnd > 0 ? part.englishKanaEnd + kanaStart : 0)
        symbols = symbols.map { $0.start.rawCount >= region.end.rawCount ? Region(start: moved($0.start), end: moved($0.end)) : $0 }
        if let edits = part.correctedWordKeyEdits { correctedWordKeyEdits = max(correctedWordKeyEdits ?? 0, edits) }
        return shift
    }

    /// 区切り(start)より後ろを打ったキーから組み立て直し，words の範囲を英単語として確定させたもの．範囲は打ったキーの位置で，前から順に並べる．
    /// 打ったキーと読みが対応していなければ nil
    public func rebuilding(from start: Boundary, words: [EnglishRange]) -> Composition? {
        guard let rawKeys else { return nil }
        let keys = Array(rawKeys)
        var built = truncated(to: start)
        var position = start.rawCount
        for item in words where item.keys.lowerBound >= position && item.keys.upperBound <= keys.count {
            built.replay(String(keys[position..<item.keys.lowerBound]), from: position, literals: literals)
            // 英単語の前に残った打ちかけの「n」は「ん」にする
            built.flushPending()
            built.freeze(rawStart: item.keys.lowerBound, kanaStart: built.kana.count, keys: String(keys[item.keys]), as: item.word, replaying: "",
                         evidence: item.evidence)
            built.literals += literals.filter { item.keys.contains($0.rawIndex) }
            position = item.keys.upperBound
        }
        built.replay(String(keys[position...]), from: position, literals: literals)
        return built
    }

    /// 英単語とみなした根拠．listed のほかは，日本語の打ち間違いの見直しで読み直せるようにしておく
    public enum EnglishEvidence: Sendable, Equatable {
        /// アプリの英単語の一覧にある．英字として入れたものとみなす
        case listed
        /// OS のスペルチェッカーだけが知る．日本語の打ち間違いの途中に出る並び(sri)も，本物の名前(Aetna)もあるので，見直しでは，確かなときに示すだけにする
        case spellCheckerOnly
        /// どの辞書にも無い
        case unlisted
    }

    /// OS のスペルチェッカーだけが知る語を，英単語として確定させているか
    public var containsSpellCheckerOnlyWord: Bool { frozenWords.contains { $0.evidence == .spellCheckerOnly } }

    /// 英単語として確定させる，打ったキーの範囲(rebuilding)
    public struct EnglishRange: Sendable, Equatable {
        public var keys: Range<Int>
        /// 確定させる語
        public var word: String
        public var evidence: EnglishEvidence

        public init(keys: Range<Int>, word: String, evidence: EnglishEvidence = .listed) {
            self.keys = keys
            self.word = word
            self.evidence = evidence
        }
    }

    /// 打ったキーを初めから入れ直し，英単語にした語を，ローマ字として読んだ読みに戻したもの．大文字・数字・記号は打ったときと同じ文字を入れる．
    /// 打ったキーと読みが対応していなければ nil
    public func replayedWithoutEnglishWords() -> Composition? {
        guard let rawKeys else { return nil }
        var composition = Composition(table: table, symbolSequences: symbolSequences)
        composition.replay(rawKeys, from: 0, literals: literals, joins: false)
        return composition
    }

    /// 読みの中の記号 1 つと，その前後を打ったキー(記号で分けた部分)．英字の名前の中の「/」「.」を見分けるのに使う
    public struct SymbolPosition: Sendable, Equatable {
        /// 打ったキー(「.」)と，その位置
        public var key: Character
        public var rawIndex: Int
        /// 読みに入っている文字(「。」)
        public var text: Character
        /// 記号の前の部分と後ろの部分の，打ったキーの範囲
        public var before: Range<Int>
        public var after: Range<Int>
        /// 記号のすぐ前と，すぐ後ろの文字が英字として入れたものか(確定させた英単語・大文字・数字)
        public var followsEnglish: Bool
        public var precedesEnglish: Bool
        /// 前後の文字がどちらも数字か
        public var isBetweenDigits: Bool
    }

    /// 1 文字で打った記号(まとめた記号を除く)を，前から順に返す．
    /// - Parameter includesPending: 末尾の打ちかけの子音も英字とみなすか(打ち終えたとき．「km/h」)
    public func symbolPositions(includesPending: Bool = false) -> [SymbolPosition] {
        guard let rawKeys, !symbols.isEmpty else { return [] }
        let keys = Array(rawKeys), kana = Array(self.kana)
        return symbols.enumerated().compactMap { index, symbol in
            guard symbol.end.rawCount == symbol.start.rawCount + 1, symbol.end.kanaCount == symbol.start.kanaCount + 1,
                  kana.indices.contains(symbol.start.kanaCount) else { return nil }
            let previous = index > 0 ? symbols[index - 1].end : Boundary(rawCount: 0, kanaCount: 0)
            let next = symbols.indices.contains(index + 1) ? symbols[index + 1].start : Boundary(rawCount: keys.count, kanaCount: kana.count)
            let isLast = index == symbols.count - 1
            // 部分の全体が英字なら，確定させていなくても英字とみなす(「km/h」の km)
            func isLetters(_ start: Int, _ end: Int, pending: String) -> Bool {
                let text = String(kana[start..<max(start, end)]) + pending
                return !text.isEmpty && text.allSatisfy { $0.isASCII && Self.isAlphanumeric($0) }
            }
            return SymbolPosition(
                key: keys[symbol.start.rawCount], rawIndex: symbol.start.rawCount, text: kana[symbol.start.kanaCount],
                before: previous.rawCount..<symbol.start.rawCount, after: symbol.end.rawCount..<next.rawCount,
                followsEnglish: symbol.start.kanaCount > previous.kanaCount
                    && (isEnglish(at: symbol.start.kanaCount - 1, in: kana) || isLetters(previous.kanaCount, symbol.start.kanaCount, pending: "")),
                precedesEnglish: next.kanaCount > symbol.end.kanaCount && isEnglish(at: symbol.end.kanaCount, in: kana)
                    || isLetters(symbol.end.kanaCount, next.kanaCount, pending: isLast && includesPending ? pending : "") && (pending.isEmpty || !isLast || includesPending),
                isBetweenDigits: symbol.start.kanaCount > 0 && kana[symbol.start.kanaCount - 1].isNumber
                    && symbol.end.kanaCount < kana.count && kana[symbol.end.kanaCount].isNumber
            )
        }
    }

    /// 読みの index 文字目が，英字として入れたものか(確定させた英単語・大文字・数字)．ローマ字として読めずに残った小文字は含めない
    private func isEnglish(at index: Int, in kana: [Character]) -> Bool {
        guard Self.isAlphanumeric(kana[index]) else { return false }
        if !kana[index].isLowercase { return true }
        if frozenWords.contains(where: { $0.kanaStart <= index && index < $0.kanaEnd }) { return true }
        return boundaries.last { $0.kanaCount == index }.map { boundary in literals.contains { $0.rawIndex == boundary.rawCount } } ?? false
    }

    /// 打ったキーの rawIndex 番目の記号を，英字の名前の一部として text に置き換える(「・」→「/」)．打ったままの読みに戻すと元の記号に戻る
    public mutating func joinSymbol(at rawIndex: Int, as text: String) {
        guard text.count == 1, let symbol = symbols.first(where: { $0.start.rawCount == rawIndex && $0.end.kanaCount == $0.start.kanaCount + 1 }),
              let index = literals.firstIndex(where: { $0.rawIndex == rawIndex }) else { return }
        let start = kana.index(kana.startIndex, offsetBy: symbol.start.kanaCount)
        kana.replaceSubrange(start...start, with: text)
        literals[index].joined = text
    }

    /// 打ったキーを順に入れ直す．from は keys の先頭の，もとの打ったキーの中の位置．
    /// joins なら，英字の名前の一部として置き換えた記号(joinSymbol)はそのまま入れる
    private mutating func replay(_ keys: String, from start: Int, literals: [Literal], joins: Bool = true) {
        var texts: [Int: Literal] = [:]
        for literal in literals { texts[literal.rawIndex] = literal }
        for (offset, key) in keys.enumerated() {
            if let literal = texts[start + offset] {
                insertLiteral(joins ? literal.joined ?? literal.text : literal.text, rawKey: key)
                if joins, literal.joined != nil, let last = self.literals.indices.last { self.literals[last] = literal }
            } else {
                insertRomaji(key)
            }
        }
    }

    /// 最後に確定させた英単語(打ったとおりの綴りのもの)の始まりから，読みの末尾までの部分．
    /// 英単語のすぐ後ろに続けて英字を打ったとき，合わせて長い英単語(「down」+「load」)になるかを調べるのに使う．
    /// 確定させた英単語が無い，その後ろに別の確定させた部分がある，後ろに何も打っていないときは nil
    public var tailFromLastFrozenWord: Tail? {
        guard let rawKeys, let word = frozenWords.last, word.kanaEnd == frozenKanaEnd, word.rawStart + word.word.count < rawKeys.count else { return nil }
        let resolved = Array(kana)
        guard word.kanaEnd <= resolved.count else { return nil }
        return Tail(keys: String(rawKeys.dropFirst(word.rawStart)), rawStart: word.rawStart, kanaStart: word.kanaStart,
                    containsInvalidRomaji: resolved[word.kanaEnd...].contains(where: Self.isASCIILetter),
                    startsWithUnconvertible: true, startsFreeRegion: false)
    }

    /// 最後に確定させた英単語の文字数(tailFromLastFrozenWord の先頭の何文字がその語か)．無ければ nil
    public var lastFrozenWordLength: Int? {
        tailFromLastFrozenWord == nil ? nil : frozenWords.last?.word.count
    }

    /// 区切りから末尾までの部分を，長いもの(前の区切り)から順に返す．打ったキーと読みの対応が外れていたら空
    /// - Parameters:
    ///   - maximumKeyCount: 打ったキーがこの数より多い部分は返さない(nil ならすべて)
    ///   - requiresInvalidRomaji: ローマ字として読めない並びを含む部分だけを返す
    ///   - requiresLowercaseLetters: 打ったキーが英小文字だけの部分と，先頭だけが大文字で残りが英小文字の部分(「Android」)だけを返す
    ///
    /// 絞り込みは，使う側が返ってきた部分をあとから同じ条件で選ぶのと同じ結果になる．長い読みでは区切りが多く，
    /// 区切りごとに末尾までのキーを文字列にすると読みの長さの 2 乗の手間になるので，要らない部分は文字列を作る前に除く
    public func tails(maximumKeyCount: Int? = nil, requiresInvalidRomaji: Bool = false, requiresLowercaseLetters: Bool = false) -> [Tail] {
        guard let rawKeys else { return [] }
        let keys = Array(rawKeys)
        let searchStart = englishSearchStart
        // まだかなになっていないローマ字(pending の「b」など)は読めない並びに数えない．
        // 数えると「konob」のような打ちかけの日本語まで英単語として補正してしまう
        let resolved = Array(kana)
        // 読みのその位置から末尾までに，ローマ字として読めなかった英字があるか(後ろから 1 回なめて求める)
        var invalidFrom = [Bool](repeating: false, count: resolved.count + 1)
        for index in resolved.indices.reversed() {
            invalidFrom[index] = invalidFrom[index + 1] || Self.isASCIILetter(resolved[index])
        }
        // キーのその位置から末尾までが，英小文字だけか
        var lowercaseFrom = [Bool](repeating: true, count: keys.count + 1)
        if requiresLowercaseLetters {
            for index in keys.indices.reversed() {
                lowercaseFrom[index] = lowercaseFrom[index + 1] && Self.isASCIILowercaseLetter(keys[index])
            }
        }
        return boundaries.compactMap { boundary in
            guard boundary.rawCount < keys.count, boundary.kanaCount >= searchStart,
                boundary.kanaCount <= resolved.count else { return nil }
            if let maximumKeyCount, keys.count - boundary.rawCount > maximumKeyCount { return nil }
            let containsInvalidRomaji = invalidFrom[boundary.kanaCount]
            if requiresInvalidRomaji, !containsInvalidRomaji { return nil }
            if requiresLowercaseLetters, !lowercaseFrom[boundary.rawCount],
               !(Self.isASCIILetter(keys[boundary.rawCount]) && lowercaseFrom[boundary.rawCount + 1]) { return nil }
            return Tail(
                keys: String(keys[boundary.rawCount...]),
                rawStart: boundary.rawCount,
                kanaStart: boundary.kanaCount,
                containsInvalidRomaji: containsInvalidRomaji,
                startsWithUnconvertible: boundary.kanaCount < resolved.count && Self.isASCIILetter(resolved[boundary.kanaCount]),
                startsFreeRegion: boundary.kanaCount == searchStart
            )
        }
    }

    /// 英字(A〜Z，a〜z)か．Character.isASCII && isLetter と同じ(Unicode の表を引かずに済ませる)
    private static func isASCIILetter(_ character: Character) -> Bool {
        guard let value = character.asciiValue else { return false }
        return (0x41...0x5A).contains(value) || (0x61...0x7A).contains(value)
    }

    /// 英小文字(a〜z)か．Character.isASCII && isLowercase && isLetter と同じ
    private static func isASCIILowercaseLetter(_ character: Character) -> Bool {
        guard let value = character.asciiValue else { return false }
        return (0x61...0x7A).contains(value)
    }

    /// 補正した英単語を読みの中に確定させる．英単語のあとに打ったキー(after)は，日本語として打ち直す．
    /// 「python」+「ha」なら，読みは「(前の読み) + python + は」になる
    /// - Parameters:
    ///   - rawStart: 英単語を打ち始めたキーの位置
    ///   - kanaStart: 英単語が読みの中で始まる位置
    ///   - keys: 英単語として打ったキー
    ///   - word: 確定させる英単語
    ///   - after: 英単語のあとに打ったキー
    ///   - evidence: 英単語とみなした根拠
    public mutating func freeze(rawStart: Int, kanaStart: Int, keys: String, as word: String, replaying after: String, evidence: EnglishEvidence = .listed) {
        let prefixKeys = String((rawKeys ?? "").prefix(rawStart))
        boundaries = boundaries.filter { $0.rawCount <= rawStart && $0.kanaCount <= kanaStart }
        kana = String(kana.prefix(kanaStart)) + word
        pending = ""
        rawKeys = prefixKeys + keys
        resolvedByLastKey = nil
        frozenKanaEnd = kana.count
        frozenWords = frozenWords.filter { $0.kanaEnd <= kanaStart }
        correctedWords = correctedWords.filter { $0.kanaEnd <= kanaStart }
        let typedLiterals = literals
        literals = literals.filter { $0.rawIndex < rawStart + keys.count }
        symbols = symbols.filter { $0.end.rawCount <= rawStart }
        if word.lowercased() == keys.lowercased() {
            frozenWords.append(FrozenWord(kanaStart: kanaStart, rawStart: rawStart, word: word, romajiReading: Self.romajiReading(of: keys, table: table), evidence: evidence))
        }
        // 打ったとおりの英単語(「python」)は英字として入れたものとみなす．綴りを直した語(「sride」→「bride」)は，
        // 日本語の打ち間違いを英単語と取り違えたことがあるので，日本語の打ち間違いの見直しで読み直せるようにしておく
        if word.lowercased() == keys.lowercased() {
            if evidence == .listed { englishKanaEnd = kana.count }
        } else {
            let edits = EditDistance.damerauLevenshtein(keys.lowercased(), word.lowercased())
            correctedWordKeyEdits = max(correctedWordKeyEdits ?? 0, edits)
            correctedWords.append(CorrectedWord(kanaStart: kanaStart, keys: rawStart..<(rawStart + keys.count), word: word))
        }
        recordBoundary()
        replay(after, from: rawStart + keys.count, literals: typedLiterals)
    }

    /// 英字として入れた部分(確定させた英単語や，Shift で打った「IME」)の直後の区切り．
    /// ここより後ろは日本語として打った部分なので，打ち間違いの見直しはここから後ろだけにする(英単語を日本語に直さない)．
    /// 英字として入れた部分が無ければ読みの先頭．その直後に区切りが無い(打ったキーと読みが対応しない)ときは nil
    public var boundaryAfterEnglish: Boundary? {
        guard englishKanaEnd > 0 else { return boundaries.first }
        return boundaries.last { $0.kanaCount == englishKanaEnd }
    }

    /// 確定させた英単語が，打ったキーの中で占める範囲．英単語の中の「nn」を な行に読み替える提案(ReadingCorrector)に使う
    public var frozenWordKeyRanges: [Range<Int>] {
        frozenWords.map { $0.rawStart..<($0.rawStart + $0.word.count) }
    }

    /// 綴りを直して確定させた英単語の，打ったキーの範囲と直した語
    public var correctedEnglishWords: [(keys: Range<Int>, word: String)] { correctedWords.map { ($0.keys, $0.word) } }

    /// 打ったキーのうち rawStart より後ろ．打ち間違いの見直し(ReadingCorrector)が，標準の綴りのキーとして読み直すのに使う．
    /// 表だけで決める表では，打ったキーを標準の綴りとして読み直せない(綴りが標準と違ってよい)ので nil．このときは見直さない
    public func standardKeys(from rawStart: Int) -> String? {
        guard table.resolution == .legacy, let rawKeys else { return nil }
        return String(rawKeys.dropFirst(rawStart))
    }

    /// 区切り(boundary)より後ろを捨てた読み．捨てた部分を打ち直す(打ち間違いを直したキーで入れ直す)ときに使う
    public func truncated(to boundary: Boundary) -> Composition {
        var copy = self
        copy.kana = String(kana.prefix(boundary.kanaCount))
        copy.pending = ""
        copy.rawKeys = rawKeys.map { String($0.prefix(boundary.rawCount)) }
        copy.boundaries = boundaries.filter { $0.rawCount <= boundary.rawCount && $0.kanaCount <= boundary.kanaCount }
        copy.resolvedByLastKey = nil
        // 確定させた英単語の途中で切ったら，英単語は残らない
        if boundary.kanaCount < frozenKanaEnd { copy.correctedWordKeyEdits = nil }
        copy.frozenKanaEnd = min(frozenKanaEnd, boundary.kanaCount)
        copy.englishKanaEnd = min(englishKanaEnd, boundary.kanaCount)
        copy.frozenWords = frozenWords.filter { $0.kanaEnd <= boundary.kanaCount }
        copy.correctedWords = correctedWords.filter { $0.kanaEnd <= boundary.kanaCount }
        copy.literals = literals.filter { $0.rawIndex < boundary.rawCount }
        copy.symbols = symbols.filter { $0.end.rawCount <= boundary.rawCount }
        return copy
    }

    private mutating func recordBoundary() {
        guard let rawKeys else { return }
        recordBoundary(at: Boundary(rawCount: rawKeys.count, kanaCount: kana.count))
    }

    private mutating func recordBoundary(at boundary: Boundary) {
        if boundaries.last != boundary { boundaries.append(boundary) }
    }

    /// ローマ字にせずそのまま足す文字(大文字の英字・数字・記号)．組み立て中のローマ字は先に確定させる
    /// - Parameter rawKey: 打ったキー．打ったキーと対応しない文字(読みを置き換えたアドレスなど)なら nil で，そのあとは打ったキーを使わない
    public mutating func insertLiteral(_ text: String, rawKey: Character? = nil) {
        flushPending()
        resolvedByLastKey = nil
        let start = rawKeys.map { Boundary(rawCount: $0.count, kanaCount: kana.count) }
        kana.append(text)
        let isAlphanumeric = text.contains(where: Self.isAlphanumeric)
        if isAlphanumeric { englishKanaEnd = kana.count }
        // 英数字のあとのハイフン(「Wi-Fi」「A-1」)は英字の続きなので，語を分ける記号に数えない
        let isSymbol = !isAlphanumeric && rawKey != "-"
        let mergedStart = mergeSymbolSequence()
        guard let rawKey, let start else {
            dropRawKeys()
            return
        }
        rawKeys?.append(rawKey)
        literals.append(Literal(rawIndex: start.rawCount, text: text))
        // 続けて打った記号を 1 つにまとめたとき(「->」→「→」)は，まとめた記号の始まりからを 1 つの記号とみなす
        if isSymbol { recordSymbol(from: mergedStart ?? start) }
        recordBoundary()
    }

    /// 打ったキーと読みが対応しなくなったので，打ったキーの記録を捨てる
    private mutating func dropRawKeys() {
        rawKeys = nil
        correctedWords = []
        literals = []
        symbols = []
    }

    /// 読みが「-」で打った長音 1 文字だけなら，それを text(数字の前の符号)に置き換える．置き換えたら true
    @discardableResult
    public mutating func replaceLeadingLongVowel(with text: String) -> Bool {
        guard kana == "ー", pending.isEmpty, rawKeys == "-" else { return false }
        kana = text
        literals = [Literal(rawIndex: 0, text: text)]
        return true
    }

    /// 読みの末尾の 1 文字(記号)を text に置き換える．数字のあいだの「/」「:」を，続く数字を打ったときに置き換えるのに使う(SymbolTable.separatorBetweenDigits)．
    /// 打ちかけのローマ字があるとき，text が 1 文字でないときは置き換えない．置き換えたら true
    @discardableResult
    public mutating func replaceLastCharacter(with text: String) -> Bool {
        guard pending.isEmpty, !kana.isEmpty, text.count == 1 else { return false }
        kana.removeLast()
        kana += text
        if let rawKeys, let last = literals.indices.last, literals[last].rawIndex == rawKeys.count - 1 { literals[last].text = text }
        return true
    }

    /// かな入力のかなを足す(R-05)．濁点・半濁点は前のかなと合わせる．打ったキーはローマ字ではないので覚えない
    public mutating func insertKana(_ text: String) {
        flushPending()
        resolvedByLastKey = nil
        dropRawKeys()
        if text.count == 1, let mark = text.first, let last = kana.last, let combined = KanaLayout.combine(last, with: mark) {
            kana.removeLast()
            kana.append(combined)
            return
        }
        kana.append(text)
    }

    public mutating func deleteBackward() {
        let before = self
        let resolved = resolvedByLastKey
        resolvedByLastKey = nil
        if !pending.isEmpty, let resolved, resolved.restoresPending, kana.hasSuffix(resolved.kana) {
            // 最後のキーで，打ったキーに無い「次の入力」が打ちかけに入った．打ちかけの 1 文字ではなく，そのキーを打つ前に戻す
            kana.removeLast(resolved.kana.count)
            pending = resolved.keys
        } else if pending.last?.isASCII == false {
            // 日本語で見せている打ちかけ(「か行」)は，1 つのキーで入ったまとまりなので，まとめて消す
            pending = ""
        } else if !pending.isEmpty {
            pending.removeLast()
            // 最後のキーを消したので，そのキーで決まったかなや英字を打ちかけに戻す(「tt」→「っt」を消すと「t」)
            if pending.isEmpty, let resolved, kana.hasSuffix(resolved.kana) {
                kana.removeLast(resolved.kana.count)
                pending = resolved.keys
            }
        } else if !kana.isEmpty {
            kana.removeLast()
        }
        // 末尾を消した読みに当たる，打ったキーの数
        let keyCount = before.pending.isEmpty ? before.keyCountAfterDeletingLastKana : before.rawKeys.map { $0.count - 1 }
        let deleted = kana.count
        if pending.isEmpty { reopenTrailingLetters() }
        // 表だけで決める表で，打ったキーに無い「次の入力」が打ちかけに入っていれば，キーの数を数えられない
        if let keyCount, before.syntheticPendingCount == 0, !(before.resolvedByLastKey?.restoresPending ?? false) {
            keepRawKeys(keyCount, deletedTo: deleted)
        } else {
            dropRawKeys()
            frozenWords = frozenWords.filter { $0.kanaEnd <= kana.count }
        }
        if isEmpty {
            containsInvalidRomaji = false
            rawKeys = ""
            boundaries = [Boundary(rawCount: 0, kanaCount: 0)]
            frozenKanaEnd = 0
            englishKanaEnd = 0
            correctedWordKeyEdits = nil
            correctedWords = []
            frozenWords = []
        }
    }

    /// 最後のかな 1 文字を消したあとの読みに当たる，打ったキーの数．キーの区切りの途中で切れて(「しゃ」→「し」)分からないときは nil．
    /// 英単語として確定させた部分とローマ字として読めずに残った英字は，1 文字が 1 キーに当たる
    private var keyCountAfterDeletingLastKana: Int? {
        guard rawKeys != nil, !kana.isEmpty else { return nil }
        let end = kana.count - 1
        if let word = frozenWords.first(where: { $0.kanaStart <= end && end < $0.kanaEnd }) { return word.rawStart + end - word.kanaStart }
        // 綴りを直した英単語は，打ったキーと文字が対応しない
        guard end >= frozenKanaEnd || boundaries.contains(where: { $0.kanaCount == end }),
              let boundary = boundaries.last(where: { $0.kanaCount <= end }) else { return nil }
        let rest = kana.dropFirst(boundary.kanaCount).dropLast()
        guard rest.allSatisfy(Self.isASCIILowercaseLetter) else { return nil }
        return boundary.rawCount + rest.count
    }

    /// 末尾を消したあとも，残った読みに当たる打ったキーの記録を残す(消したあとに打った英単語も見分けられるようにする)．
    /// 途中まで消した英単語は，残った綴りの英単語とみなす．続きを打つと，また長い英単語になる
    private mutating func keepRawKeys(_ count: Int, deletedTo deleted: Int) {
        rawKeys = rawKeys.map { String($0.prefix(count)) }
        literals = literals.filter { $0.rawIndex < count }
        symbols = symbols.filter { $0.end.rawCount <= count }
        boundaries = boundaries.filter { $0.rawCount <= count - pending.count && $0.kanaCount <= kana.count }
        if let word = frozenWords.first(where: { $0.kanaStart < deleted && deleted < $0.kanaEnd }) {
            let rest = String(word.word.prefix(deleted - word.kanaStart))
            frozenWords = frozenWords.filter { $0.kanaEnd <= word.kanaStart }
                + [FrozenWord(kanaStart: word.kanaStart, rawStart: word.rawStart, word: rest, romajiReading: Self.romajiReading(of: rest.lowercased(), table: table),
                              evidence: word.evidence)]
        } else {
            frozenWords = frozenWords.filter { $0.kanaEnd <= kana.count }
        }
        correctedWords = correctedWords.filter { $0.kanaEnd <= kana.count }
        frozenKanaEnd = min(frozenKanaEnd, kana.count)
        englishKanaEnd = min(englishKanaEnd, kana.count)
        if pending.isEmpty { recordBoundary() }
    }

    /// 変換で先頭の readingCount 文字ぶんを確定したとき，残りの読みだけにする
    public mutating func dropReadingPrefix(_ readingCount: Int) {
        let whole = kana + finalizedPending
        guard readingCount < whole.count else {
            self = Composition(table: table)
            return
        }
        if readingCount <= kana.count {
            kana = String(kana.dropFirst(readingCount))
            frozenWords = frozenWords.compactMap { word in
                guard word.kanaStart >= readingCount else { return nil }
                var shifted = word
                shifted.kanaStart -= readingCount
                return shifted
            }
        } else {
            // 末尾の「ん」まで確定した場合は，ローマ字の残りも消える
            kana = ""
            pending = ""
            frozenWords = []
        }
        dropRawKeys()
        containsInvalidRomaji = false
    }

    // MARK: - ローマ字の解決

    private mutating func resolvePending() {
        while !pending.isEmpty {
            switch resolveRepeatedConsonant() {
            case .waits: return
            case .left: continue
            case .none: break
            }
            if let kanaText = table.entries[pending], !table.isPrefix(pending) {
                kana.append(kanaText)
                pending = ""
                return
            }
            if table.isPrefix(pending) || pending == "n" {
                return
            }
            let characters = Array(pending)
            let first = characters[0]
            // 子音の重ね打ちは促音．「matcha」の「tc」も促音として扱う
            if characters.count >= 2,
                (first == characters[1] && Self.consonants.contains(first)) || (first == "t" && characters[1] == "c") {
                kana.append("っ")
                pending.removeFirst()
                continue
            }
            if first == "n", characters.count >= 2, !Self.vowelsAndY.contains(characters[1]) {
                kana.append("ん")
                pending.removeFirst()
                // 「ん」のあとはかなの区切り．続く子音がまだかなになっていなくても記録する
                // (記録しないと「kissaten」+「de」の「ten」を，終わりがかなの区切りに合わない英単語とみなしてしまう)
                if let rawKeys { recordBoundary(at: Boundary(rawCount: rawKeys.count - pending.count, kanaCount: kana.count)) }
                continue
            }
            // どの綴りにもならないので，先頭の文字を英字のまま残す
            kana.append(first)
            containsInvalidRomaji = true
            pending.removeFirst()
        }
    }

    /// 続けて打った同じ子音(「面白いwww」「10mm」)の扱い
    private enum RepeatedConsonant {
        /// 待つ並びではない．綴りとして解決する
        case none
        /// 続きのキーを待つ(打ち切れば打ったとおりの「www」「mm」)
        case waits
        /// 並びを打ったとおりに読みに入れた．打ちかけには続きが残る
        case left
    }

    /// 2 つ以上続けて打った w を，すぐ促音にせずに待つ．続くキーで，次のように決める．
    /// - 打ち切ったとき(確定・変換・記号)は，打ったとおり(「wwww」→「wwww」)
    /// - 最後の w と綴りになるとき(「wwa」「wwha」)は，今までどおり促音(「っわ」「っうぁ」)
    /// - 綴りにならないとき(「wwwdesu」「wwwyabai」)は，w を打ったとおりに残し，続きを読む(「wwwです」「wwwやばい」)
    /// w が 1 つだけのときは対象にしない(「w」は今までも打ったとおり)．「ww」を促音にしない表でも働かせない．
    /// w のほかの子音も，数字と「#」「_」の直後だけは同じに待つ．「10mm」「0xff」「id_ff」を「10っm」にせず，「1kkai」は今までどおり「1っかい」になる
    private mutating func resolveRepeatedConsonant() -> RepeatedConsonant {
        guard let first = pending.first, first == "w" || (Self.consonants.contains(first) && followsCode) else { return .none }
        let count = pending.prefix { $0 == first }.count
        guard count >= 2, table.doublesConsonant(first) else { return .none }
        if count == pending.count { return .waits }
        let spelling = String(pending.dropFirst(count - 1))
        if table.isPrefix(spelling) { return .waits }
        guard table.entries[spelling] == nil else { return .none }
        kana.append(String(pending.prefix(count)))
        containsInvalidRomaji = true
        pending.removeFirst(count)
        return .left
    }

    /// 打ちかけの前が，数字か「#」「_」か(数や識別子の途中)
    private var followsCode: Bool {
        guard let last = kana.last else { return false }
        return ["#", "＃", "_", "＿"].contains(last) || (Self.isAlphanumeric(last) && last.isNumber)
    }

    // MARK: - 表だけでの解決(RomajiTable.Resolution.tableDriven)

    /// 表だけで決める表でローマ字を足す．促音や「ん」も表の行で決まるので，ここには綴りの決まりを書かない
    private mutating func insertRomajiByTable(_ character: Character) {
        rawKeys?.append(character)
        let lowered = Character(character.lowercased())
        if pending.isEmpty { syntheticPendingCount = 0 }
        let before = pending
        pending.append(lowered)
        let keys = pending
        let kanaCount = kana.count
        let addedSynthetic = resolvePendingByTable()
        if pending.isEmpty {
            resolvedByLastKey = nil
        } else if addedSynthetic {
            resolvedByLastKey = Reopenable(kana: String(kana.dropFirst(kanaCount)), keys: before, restoresPending: true)
        } else {
            resolvedByLastKey = kana.count > kanaCount
                ? Reopenable(kana: String(kana.dropFirst(kanaCount)), keys: String(keys.dropLast(pending.count))) : nil
        }
        if let start = mergeSymbolSequence() { recordSymbol(from: start) }
        if pending.isEmpty { recordBoundary() }
    }

    /// 打ちかけを表で解決する．時間切れは使わず，打ったキーだけで決める．
    /// 1. 打ちかけが綴りそのもので，もっと長い綴りの途中でなければ，かなにして「次の入力」を打ちかけにする
    /// 2. どれかの綴りの途中なら，次のキーを待つ
    /// 3. どちらでもなければ，打ちかけの頭に当たるいちばん長い綴りをかなにし，「次の入力」と残りのキーを打ちかけにする
    /// 4. 頭に当たる綴りも無ければ，先頭の文字を英字のまま残す
    /// - Returns: 打ったキーに無い「次の入力」を打ちかけに入れたか
    private mutating func resolvePendingByTable() -> Bool {
        var addedSynthetic = false
        while !pending.isEmpty {
            // 打ったキーに無い「次の入力」が混ざった打ちかけは，打ったとおりの w とは言えない
            if syntheticPendingCount == 0 {
                switch resolveRepeatedConsonant() {
                case .waits: return addedSynthetic
                case .left: continue
                case .none: break
                }
            }
            let match: (length: Int, output: String)?
            if table.isPrefix(pending) {
                return addedSynthetic
            } else if let output = table.entries[pending] {
                match = (pending.count, output)
            } else {
                match = table.longestMatch(atHeadOf: pending, excludingWhole: true)
            }
            guard let match else {
                kana.append(pending.removeFirst())
                containsInvalidRomaji = true
                syntheticPendingCount = max(0, syntheticPendingCount - 1)
                continue
            }
            let consumed = String(pending.prefix(match.length))
            let next = table.nexts[consumed] ?? ""
            appendTableOutput(match.output)
            // 「次の入力」が打ったキーの末尾(「tt」の 2 つめの t)なら，打ちかけは打ったキーのまま．違えば打ったキーに無い文字が入る
            let nextIsTyped = syntheticPendingCount == 0 && consumed.hasSuffix(next)
            if !nextIsTyped {
                syntheticPendingCount = next.count + max(0, syntheticPendingCount - match.length)
                if !next.isEmpty { addedSynthetic = true }
            }
            pending = next + pending.dropFirst(match.length)
            // 行がキーを使い切って，後ろに打ったキーだけが残ったところはかなの区切り(「n」+「k」の「ん」のあと)．
            // 「次の入力」に残したキー(「っ」のあとの t)は次のかなと分けられないので，そこは区切りにしない
            if next.isEmpty, syntheticPendingCount == 0, !pending.isEmpty, let rawKeys {
                recordBoundary(at: Boundary(rawCount: rawKeys.count - pending.count, kanaCount: kana.count))
            }
        }
        return addedSynthetic
    }

    /// 読めずに英字のまま残した末尾の文字を，打ちかけのローマ字に戻す．
    /// 「sk」の k を消したあとに「ya」と打ったら「sや」ではなく「しゃ」にするため．
    /// 英字は，次のキーと綴りにならなかったので残したものなので，そのキーを消したら打ちかけに戻すのが打った順と合う．
    /// 綴りの頭になる末尾のうち，いちばん長いものを戻す．英字として入れた部分(確定させた英単語・大文字)は戻さない
    private mutating func reopenTrailingLetters() {
        let start = max(frozenKanaEnd, englishKanaEnd)
        let letters = String(kana.dropFirst(start).reversed().prefix { $0.isASCII && $0.isLowercase && $0.isLetter }.reversed())
        guard let reopened = letters.indices.lazy.map({ String(letters[$0...]) }).first(where: table.isPrefix) else { return }
        kana.removeLast(reopened.count)
        pending = reopened
    }

    /// 表の行の出力を読みに足す．かなを 1 つずつ打つ配列の表では，濁点・半濁点を前のかなと合わせる(合わせられなければ記号のまま)
    private mutating func appendTableOutput(_ output: String) {
        guard table.combinesMarks, output.count == 1, let mark = output.first, kana.count > frozenKanaEnd, let last = kana.last,
              let combined = KanaLayout.combine(last, with: mark) else {
            kana.append(output)
            return
        }
        kana.removeLast()
        kana.append(combined)
    }

    private mutating func flushPending() {
        if table.resolution == .tableDriven {
            let finalized = table.finalized(pending)
            kana.append(finalized.reading)
            if !finalized.isWhollyRead { containsInvalidRomaji = true }
            pending = ""
            return
        }
        kana.append(Self.finalize(pending))
        if !pending.isEmpty, Self.finalize(pending) == pending {
            containsInvalidRomaji = true
        }
        pending = ""
    }

    private static func finalize(_ pending: String) -> String {
        switch pending {
        case "n": "ん"
        default: pending
        }
    }

    /// 英数字か(半角と全角)．全角の英数字は設定(英字・数字の幅)で全角にして入れたもの
    public static func isAlphanumeric(_ character: Character) -> Bool {
        guard character.unicodeScalars.count == 1, let scalar = character.unicodeScalars.first else { return false }
        if scalar.isASCII { return character.isLetter || character.isNumber }
        return (0xFF10...0xFF19).contains(scalar.value) || (0xFF21...0xFF3A).contains(scalar.value) || (0xFF41...0xFF5A).contains(scalar.value)
    }

    private static let vowelsAndY: Set<Character> = ["a", "i", "u", "e", "o", "y"]
    private static let consonants: Set<Character> = Set("bcdfghjklmpqrstvwxyz")

    public static func == (lhs: Composition, rhs: Composition) -> Bool {
        lhs.kana == rhs.kana && lhs.pending == rhs.pending && lhs.rawKeys == rhs.rawKeys
            && lhs.containsInvalidRomaji == rhs.containsInvalidRomaji && lhs.boundaries == rhs.boundaries
    }
}

extension Composition: CustomStringConvertible, CustomDebugStringConvertible {
    // 読みは入力内容そのものなので，ログには長さだけを出す
    public var description: String { "Composition(length: \(displayReading.count))" }
    public var debugDescription: String { description }
}

extension Composition.Tail: CustomStringConvertible, CustomDebugStringConvertible {
    // 打ったキーは入力内容なので，ログには長さと位置だけを出す
    public var description: String { "Tail(keysLength: \(keys.count), rawStart: \(rawStart), kanaStart: \(kanaStart))" }
    public var debugDescription: String { description }
}
