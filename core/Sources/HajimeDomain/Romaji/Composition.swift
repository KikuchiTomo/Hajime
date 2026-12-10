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
    /// 「nn」のあとの母音の位置．語によって「ん+あ行」(hannei → はんえい)か「ん+な行」(onna → おんな)かが
    /// 変わるので，どちらの読みにも切り替えられるようにしておく．どちらにするかは変換の点数で決める(NasalReadingResolver)
    public private(set) var nasalAmbiguities: [NasalAmbiguity] = []
    /// 綴りを直して確定させた英単語(「pthon」→「python」)のうち，キーを最も多く変えた数．無ければ nil．
    /// 日本語の打ち間違いの見直しは，これより多くキーを変える直しで英単語を消さない
    public private(set) var correctedWordKeyEdits: Int?
    /// 直前に「nn」を「ん」にした位置．次にかなになった文字が母音なら，そこを nasalAmbiguities に加える
    private var nasalWatchIndex: Int?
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

    /// 「nn」のあとの母音 1 つぶん．kanaIndex は読みの中の位置
    public struct NasalAmbiguity: Sendable, Equatable {
        public var kanaIndex: Int
        /// 「ん+あ行」の形(「え」)と「ん+な行」の形(「ね」)
        public var vowelForm: String
        public var naRowForm: String
        public var usesNaRow: Bool
        /// 前に読みを比べたとき，母音のあとに何文字あったか．比べ直すかどうかを決めるのに使う
        /// 前に比べたときの，母音のあとの文字．同じなら比べ直さない．数ではなく文字で覚えるのは，打ちかけのローマ字(「ふんにk」)が
        /// かなになったとき(「ふんにき」)に数が変わらず，比べ直さなくなるため(hunniki → 糞に来)
        public var evaluatedFollowingText: String?

        public var currentForm: String { usesNaRow ? naRowForm : vowelForm }
        /// 読みの中で，この母音のあとに続く文字数
        public func followingCount(in reading: String) -> Int {
            reading.count - kanaIndex - currentForm.count
        }

        /// 読みの中で，この母音のあとに続く文字
        public func followingText(in reading: String) -> String {
            String(reading.dropFirst(kanaIndex + currentForm.count))
        }
    }

    /// あ行・や行の文字と，前に「n」を足したときの文字
    private static let naRowForms: [(vowel: String, naRow: String)] = [
        ("あ", "な"), ("い", "に"), ("う", "ぬ"), ("え", "ね"), ("お", "の"),
        ("や", "にゃ"), ("ゆ", "にゅ"), ("よ", "にょ"),
    ]

    /// 確定させた英単語 1 つ．kanaStart は読みの中で英単語が始まる位置，rawStart は打ったキーの中で英単語が始まる位置．
    /// romajiReading は英単語のキーだけをローマ字として読んだかな．綴りの途中で終わる英単語(「met」+「yaku」の met)は読めないので nil
    private struct FrozenWord: Sendable, Equatable {
        var kanaStart: Int
        var rawStart: Int
        var word: String
        var romajiReading: String?

        var kanaEnd: Int { kanaStart + word.count }
    }

    public struct Boundary: Sendable, Equatable {
        public var rawCount: Int
        public var kanaCount: Int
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
        /// その部分が，英単語を探してよい範囲の先頭(読みの先頭か，確定させた英単語の直後)から始まるか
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
        guard !frozenWords.isEmpty else { return nil }
        let original = Array(conversionReading)
        var characters = original
        var replaced = false
        for (index, word) in frozenWords.enumerated().reversed() where word.kanaEnd <= original.count {
            if let reading = word.romajiReading {
                characters.replaceSubrange(word.kanaStart..<word.kanaEnd, with: Array(reading))
                replaced = true
            } else {
                // 後ろのかなの区切りを近いものから試し，英単語から区切りまでのキーが読めたところまでを置き換える．次の英単語は越えない
                let limit = frozenWords.indices.contains(index + 1) ? frozenWords[index + 1].kanaStart : original.count
                let ends = (boundaries.map(\.kanaCount) + [original.count]).filter { $0 > word.kanaEnd && $0 <= limit }.sorted()
                for end in ends {
                    guard let reading = romajiReading(ofReading: word.kanaStart..<end) else { continue }
                    characters.replaceSubrange(word.kanaStart..<end, with: Array(reading))
                    replaced = true
                    break
                }
            }
        }
        return replaced ? String(characters) : nil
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
        // 「nn」は必ず「ん」にする．次の文字と組ませない．
        // 「hunniki」は「ふんいき」，「konnnitiha」は「こんにちは」になり，「おんな」は「onnna」と打つ．
        // 多くの日本語入力と同じ決まりで，打つ人の指の癖に合わせるため
        if pending == "n" && lowered == "n" {
            kana.append("ん")
            pending = ""
            nasalWatchIndex = kana.count
            resolvedByLastKey = nil
            recordBoundary()
            return
        }
        let watch = nasalWatchIndex
        nasalWatchIndex = nil
        pending.append(lowered)
        let keys = pending
        let kanaCount = kana.count
        resolvePending()
        resolvedByLastKey = !pending.isEmpty && kana.count > kanaCount
            ? Reopenable(kana: String(kana.dropFirst(kanaCount)), keys: String(keys.dropLast(pending.count))) : nil
        if let watch { noteNasalAmbiguity(at: watch) }
        mergeSymbolSequence()
        if pending.isEmpty { recordBoundary() }
    }

    /// 続けて打った記号を 1 つにまとめる(「ー＞」→「→」)．規則は SymbolSequenceSet
    private mutating func mergeSymbolSequence() {
        guard pending.isEmpty, let match = symbolSequences.match(suffixOf: kana) else { return }
        kana.removeLast(match.length)
        kana.append(match.symbol)
        // まとめた記号の途中を指す記録は使えないので外す
        boundaries = boundaries.filter { $0.kanaCount <= kana.count }
        nasalAmbiguities = nasalAmbiguities.filter { $0.kanaIndex + $0.currentForm.count <= kana.count }
        frozenKanaEnd = min(frozenKanaEnd, kana.count)
        englishKanaEnd = min(englishKanaEnd, kana.count)
        frozenWords = frozenWords.filter { $0.kanaEnd <= kana.count }
    }

    /// 「nn」の直後にかなになった文字が母音(や行を含む)なら，両方の読みを持てるように記録する
    private mutating func noteNasalAmbiguity(at index: Int) {
        let characters = Array(kana)
        guard characters.count > index else {
            // 「nny」の「y」のように，まだかなになっていない．次のキーまで見張る
            if !pending.isEmpty { nasalWatchIndex = index }
            return
        }
        let following = String(characters[index...])
        guard let form = Self.naRowForms.first(where: { following.hasPrefix($0.vowel) }) else { return }
        nasalAmbiguities.append(NasalAmbiguity(kanaIndex: index, vowelForm: form.vowel, naRowForm: form.naRow, usesNaRow: false, evaluatedFollowingText: nil))
    }

    /// 読みを比べたことを記録する
    public mutating func markNasalEvaluated(at position: Int, followingText: String) {
        guard nasalAmbiguities.indices.contains(position) else { return }
        nasalAmbiguities[position].evaluatedFollowingText = followingText
    }

    /// 「nn」のあとの母音を「ん+あ行」と「ん+な行」のどちらで読むかを切り替える
    public mutating func setNasalReading(at position: Int, usesNaRow: Bool) {
        guard nasalAmbiguities.indices.contains(position), nasalAmbiguities[position].usesNaRow != usesNaRow else { return }
        let ambiguity = nasalAmbiguities[position]
        let old = ambiguity.currentForm
        nasalAmbiguities[position].usesNaRow = usesNaRow
        let new = nasalAmbiguities[position].currentForm
        var characters = Array(kana)
        characters.replaceSubrange(ambiguity.kanaIndex..<(ambiguity.kanaIndex + old.count), with: Array(new))
        kana = String(characters)
        // 文字数が変わる(「や」→「にゃ」)ときは，後ろの位置をずらす
        let delta = new.count - old.count
        guard delta != 0 else { return }
        for i in nasalAmbiguities.indices where nasalAmbiguities[i].kanaIndex > ambiguity.kanaIndex {
            nasalAmbiguities[i].kanaIndex += delta
        }
        for i in boundaries.indices where boundaries[i].kanaCount > ambiguity.kanaIndex {
            boundaries[i].kanaCount += delta
        }
        if frozenKanaEnd > ambiguity.kanaIndex { frozenKanaEnd += delta }
        for i in frozenWords.indices where frozenWords[i].kanaStart > ambiguity.kanaIndex {
            frozenWords[i].kanaStart += delta
        }
        if englishKanaEnd > ambiguity.kanaIndex { englishKanaEnd += delta }
    }

    /// 読みのうち，英単語として確定させた部分の終わり(ここより後ろが，これから英単語を探す部分)
    public var frozenReadingEnd: Int { min(frozenKanaEnd, kana.count) }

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
            guard boundary.rawCount < keys.count, boundary.kanaCount >= frozenKanaEnd,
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
                startsFreeRegion: boundary.kanaCount == frozenKanaEnd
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
    ///   - after: 英単語のあとに打ったキー(ローマ字だけ)
    public mutating func freeze(rawStart: Int, kanaStart: Int, keys: String, as word: String, replaying after: String) {
        let prefixKeys = String((rawKeys ?? "").prefix(rawStart))
        boundaries = boundaries.filter { $0.rawCount <= rawStart && $0.kanaCount <= kanaStart }
        kana = String(kana.prefix(kanaStart)) + word
        pending = ""
        rawKeys = prefixKeys + keys
        nasalAmbiguities = nasalAmbiguities.filter { $0.kanaIndex < kanaStart }
        nasalWatchIndex = nil
        resolvedByLastKey = nil
        frozenKanaEnd = kana.count
        frozenWords = frozenWords.filter { $0.kanaEnd <= kanaStart }
        if word.lowercased() == keys.lowercased() {
            frozenWords.append(FrozenWord(kanaStart: kanaStart, rawStart: rawStart, word: word, romajiReading: Self.romajiReading(of: keys, table: table)))
        }
        // 打ったとおりの英単語(「python」)は英字として入れたものとみなす．綴りを直した語(「sride」→「bride」)は，
        // 日本語の打ち間違いを英単語と取り違えたことがあるので，日本語の打ち間違いの見直しで読み直せるようにしておく
        if word.lowercased() == keys.lowercased() {
            englishKanaEnd = kana.count
        } else {
            let edits = EditDistance.damerauLevenshtein(keys.lowercased(), word.lowercased())
            correctedWordKeyEdits = max(correctedWordKeyEdits ?? 0, edits)
        }
        recordBoundary()
        for key in after {
            insertRomaji(key)
        }
    }

    /// 英字として入れた部分(確定させた英単語や，Shift で打った「IME」)の直後の区切り．
    /// ここより後ろは日本語として打った部分なので，打ち間違いの見直しはここから後ろだけにする(英単語を日本語に直さない)．
    /// 英字として入れた部分が無ければ読みの先頭．その直後に区切りが無い(打ったキーと読みが対応しない)ときは nil
    public var boundaryAfterEnglish: Boundary? {
        guard englishKanaEnd > 0 else { return boundaries.first }
        return boundaries.last { $0.kanaCount == englishKanaEnd }
    }

    /// 打ったキーのうち rawStart より後ろを，今の読みになるように綴り直した並び．
    /// 「nn」のあとをな行で読んでいるところ(「honno」→「ほんの」)は n を 1 つ足す(「honnno」)．
    /// 打ち間違いの訂正は，キーの並びを表の読み(「nn」のあとはあ行)で読んで打ったままの読みと比べるので，読みをそろえるのに使う．
    /// キーと読みの対応が外れていたら nil
    public func spelledKeys(from rawStart: Int) -> String? {
        // 表だけで決める表では，打ったキーを標準の綴りとして読み直せない(綴りが標準と違ってよい)ので，綴り直さない．
        // 打ち間違いの見直し(ReadingCorrector)は，これが nil のときは見直さない
        guard table.resolution == .legacy else { return nil }
        guard let rawKeys else { return nil }
        var keys = Array(rawKeys)
        for ambiguity in nasalAmbiguities.reversed() where ambiguity.usesNaRow {
            // 「nn」を「ん」にしたときに，その位置(母音の前)で区切りを記録している
            guard let boundary = boundaries.first(where: { $0.kanaCount == ambiguity.kanaIndex }), boundary.rawCount <= keys.count else { return nil }
            guard boundary.rawCount > rawStart else { continue }
            keys.insert("n", at: boundary.rawCount)
        }
        return String(keys.dropFirst(rawStart))
    }

    /// 区切り(boundary)より後ろを捨てた読み．捨てた部分を打ち直す(打ち間違いを直したキーで入れ直す)ときに使う
    public func truncated(to boundary: Boundary) -> Composition {
        var copy = self
        copy.kana = String(kana.prefix(boundary.kanaCount))
        copy.pending = ""
        copy.rawKeys = rawKeys.map { String($0.prefix(boundary.rawCount)) }
        copy.boundaries = boundaries.filter { $0.rawCount <= boundary.rawCount && $0.kanaCount <= boundary.kanaCount }
        copy.nasalAmbiguities = nasalAmbiguities.filter { $0.kanaIndex + $0.currentForm.count <= boundary.kanaCount }
        copy.nasalWatchIndex = nil
        copy.resolvedByLastKey = nil
        // 確定させた英単語の途中で切ったら，英単語は残らない
        if boundary.kanaCount < frozenKanaEnd { copy.correctedWordKeyEdits = nil }
        copy.frozenKanaEnd = min(frozenKanaEnd, boundary.kanaCount)
        copy.englishKanaEnd = min(englishKanaEnd, boundary.kanaCount)
        copy.frozenWords = frozenWords.filter { $0.kanaEnd <= boundary.kanaCount }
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
    public mutating func insertLiteral(_ text: String, rawKey: Character? = nil) {
        flushPending()
        nasalWatchIndex = nil
        resolvedByLastKey = nil
        kana.append(text)
        if text.contains(where: Self.isAlphanumeric) { englishKanaEnd = kana.count }
        mergeSymbolSequence()
        if let rawKey {
            rawKeys?.append(rawKey)
            recordBoundary()
        } else {
            rawKeys = nil
        }
    }

    /// 読みが「-」で打った長音 1 文字だけなら，それを text(数字の前の符号)に置き換える．置き換えたら true
    @discardableResult
    public mutating func replaceLeadingLongVowel(with text: String) -> Bool {
        guard kana == "ー", pending.isEmpty, rawKeys == "-" else { return false }
        kana = text
        return true
    }

    /// 読みの末尾の 1 文字(記号)を text に置き換える．数字のあいだの「/」「:」を，続く数字を打ったときに置き換えるのに使う(SymbolTable.separatorBetweenDigits)．
    /// 打ちかけのローマ字があるとき，text が 1 文字でないときは置き換えない．置き換えたら true
    @discardableResult
    public mutating func replaceLastCharacter(with text: String) -> Bool {
        guard pending.isEmpty, !kana.isEmpty, text.count == 1 else { return false }
        kana.removeLast()
        kana += text
        return true
    }

    /// かな入力のかなを足す(R-05)．濁点・半濁点は前のかなと合わせる．打ったキーはローマ字ではないので覚えない
    public mutating func insertKana(_ text: String) {
        flushPending()
        nasalWatchIndex = nil
        resolvedByLastKey = nil
        rawKeys = nil
        if text.count == 1, let mark = text.first, let last = kana.last, let combined = KanaLayout.combine(last, with: mark) {
            kana.removeLast()
            kana.append(combined)
            return
        }
        kana.append(text)
    }

    public mutating func deleteBackward() {
        rawKeys = nil
        nasalWatchIndex = nil
        let resolved = resolvedByLastKey
        resolvedByLastKey = nil
        if !pending.isEmpty, let resolved, resolved.restoresPending, kana.hasSuffix(resolved.kana) {
            // 最後のキーで，打ったキーに無い「次の入力」が打ちかけに入った．打ちかけの 1 文字ではなく，そのキーを打つ前に戻す
            kana.removeLast(resolved.kana.count)
            pending = resolved.keys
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
        if pending.isEmpty { reopenTrailingLetters() }
        frozenWords = frozenWords.filter { $0.kanaEnd <= kana.count }
        // 消した文字にかかっていた「nn」の読みの記録は外す．残った分は，あとの文字が変わったので比べ直す
        nasalAmbiguities = nasalAmbiguities.filter { $0.kanaIndex + $0.currentForm.count <= kana.count }
        for i in nasalAmbiguities.indices { nasalAmbiguities[i].evaluatedFollowingText = nil }
        if isEmpty {
            containsInvalidRomaji = false
            rawKeys = ""
            boundaries = [Boundary(rawCount: 0, kanaCount: 0)]
            frozenKanaEnd = 0
            englishKanaEnd = 0
            correctedWordKeyEdits = nil
            frozenWords = []
        }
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
            nasalAmbiguities = nasalAmbiguities.compactMap { ambiguity in
                guard ambiguity.kanaIndex >= readingCount else { return nil }
                var shifted = ambiguity
                shifted.kanaIndex -= readingCount
                return shifted
            }
        } else {
            // 末尾の「ん」まで確定した場合は，ローマ字の残りも消える
            kana = ""
            pending = ""
            nasalAmbiguities = []
            frozenWords = []
        }
        rawKeys = nil
        containsInvalidRomaji = false
    }

    // MARK: - ローマ字の解決

    private mutating func resolvePending() {
        while !pending.isEmpty {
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

    // MARK: - 表だけでの解決(RomajiTable.Resolution.tableDriven)

    /// 表だけで決める表でローマ字を足す．促音や「ん」も表の行で決まるので，ここには綴りの決まりを書かない
    private mutating func insertRomajiByTable(_ character: Character) {
        rawKeys?.append(character)
        let lowered = Character(character.lowercased())
        // 「nn」のあとの母音の読み分け(nasalAmbiguities)は標準の綴りを前提にするので，記録しない
        nasalWatchIndex = nil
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
        mergeSymbolSequence()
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
            kana.append(match.output)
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
            && lhs.nasalAmbiguities == rhs.nasalAmbiguities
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

extension Composition.NasalAmbiguity: CustomStringConvertible, CustomDebugStringConvertible {
    public var description: String { "NasalAmbiguity(kanaIndex: \(kanaIndex), usesNaRow: \(usesNaRow))" }
    public var debugDescription: String { description }
}
