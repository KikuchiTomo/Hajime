/// 入力方式(R-05)
public enum InputStyle: String, Sendable, Equatable, Codable, CaseIterable {
    /// ローマ字入力
    case romaji
    /// JIS かな配列のかな入力
    case kana
    /// 英語のまま入力し，ローマ字として読める並びには日本語の候補を出す(EN 入力)．Tab で日本語にする
    case english
    /// 英語で打ちながら，日本語にできる語は語ごとに見分けて日本語にする(英字入力(自動))
    case englishAuto
    /// 文字のキーと左右の親指キーを同時に打って，かなを選ぶ親指シフト入力(ThumbShiftLayout)
    case thumbShift

    /// 英字のまま打つ方式か(英字入力と英字入力(自動))
    public var typesLetters: Bool {
        switch self {
        case .english, .englishAuto: true
        case .romaji, .kana, .thumbShift: false
        }
    }

    /// キーの位置からかなを決める方式か(かな入力と親指シフト入力)．キーボードの配列の設定とローマ字の表を使わない
    public var typesKana: Bool {
        switch self {
        case .kana, .thumbShift: true
        case .romaji, .english, .englishAuto: false
        }
    }

    /// この方式で event のキーを打ったときのかな．かなを打つ方式でないとき・かなの無いキーは nil
    public func kana(for event: KeyEvent, settings: Settings) -> String? {
        switch self {
        case .kana: KanaLayout.text(for: event, settings: settings)
        case .thumbShift: event.chordText
        case .romaji, .english, .englishAuto: nil
        }
    }

    /// キー(入力方式の切り替え)で順に切り替える方式．親指シフト入力は使う人だけが設定の画面で選ぶ
    /// (順に入れると，ほかの方式を使う人の切り替えの回数が変わる)
    public static let cycled: [InputStyle] = [.romaji, .kana, .english, .englishAuto]
}

/// 英字を打つときのキーボードの配列．ローマ字入力と EN 入力で，どのキーでどの英字が入るかを決める．
/// かな入力はキーの位置からかなを決めるので，この設定によらない
public enum KeyboardLayout: String, Sendable, Equatable, Codable, CaseIterable {
    /// OS で最後に使った英字の配列のまま
    case system
    case abc
    case us
    case dvorak
    /// Dvorak．Command を押している間だけ QWERTY
    case dvorakQwertyCommand
    case colemak
    /// 大西配列(作者 大西拓磨)
    case onishi
    /// Colemak-DH(ANSI)
    case colemakDH
    /// Workman(作者 OJ Bucao)
    case workman

    /// macOS の OS が持つ配列か．持たない配列は，macOS では OS の配列に切り替えられないので設定の画面に並べない
    /// (Windows と Linux は，キーの位置から文字を決める自前の表で打つ)
    public var isProvidedByMacOS: Bool {
        switch self {
        case .system, .abc, .us, .dvorak, .dvorakQwertyCommand, .colemak: true
        case .onishi, .colemakDH, .workman: false
        }
    }
}

/// Space で変換したときに最初に選ぶ文節
public enum InitialFocus: String, Sendable, Equatable, Codable, CaseIterable {
    /// 文の先頭
    case start
    /// 文の末尾
    case end
    /// 誤変換の可能性がいちばん高い文節
    case automatic
}

/// 分岐図のウィンドウの幅の決め方
public enum BranchWindowWidth: String, Sendable, Equatable, Codable, CaseIterable {
    /// 中身に合わせる．枝が右に入らなければウィンドウを広げる(枝の向きはいつも同じ)
    case fit
    /// 幹の幅のまま変えない．枝が右に入らなければ，左右に反転して左へ出す
    case fixed
}

/// 変換中の → ← キーの動き(R-17 の「矢印キーで木をたどる」)．
/// 「意味・連想・マクロへ移動」(`enterBranch`)を割り当てた矢印キーのときだけ効く．枝に入ったあとの矢印の動きは，どれでも同じ
public enum ConvertingArrowStyle: String, Sendable, Equatable, Codable, CaseIterable {
    /// 候補の上の → は，意味・連想・マクロの丸があれば最初の丸へ，無ければ次の文節へ移る(バージョン 23 までの既定)
    case automatic
    /// 候補の上・幹の上の → は次の文節，← は前の文節．先の枝へは連想変換のキーでだけ入る
    case segment
    /// 候補の上の → はいつも先の枝へ入り，丸が無ければ何もしない．文節は Tab・⇧Tab と，枝と反対の側の矢印で移る
    case branch
}

/// 語の意味(R-08)を候補のウィンドウのどこに出すか
public enum MeaningPlacement: String, Sendable, Equatable, Codable, CaseIterable {
    /// 候補の右．一覧は選んでいる候補を指すカードにし，分岐図は選んでいる候補の先に意味の枝を伸ばす
    case side
    /// 候補の下(足元の上)
    case below
}

/// 打っているあいだにウィンドウ(入力中の候補・入力中の予測)を出すか
public enum SuggestionDisplay: String, Sendable, Equatable, Codable, CaseIterable {
    case off
    /// ライブ変換がオフのときだけ出す(ライブ変換で文が見えているときは要らない)
    case whenLiveConversionOff
    case always
}

/// 打っているあいだに予測のウィンドウ(入力中の予測)を出すか
public enum PredictionDisplay: String, Sendable, Equatable, Codable, CaseIterable {
    case off
    /// ライブ変換がオフのときだけ出す
    case whenLiveConversionOff
    case always
    /// 打鍵が設定の時間(Settings.predictionDelay)止まったら出す．打ち続けているあいだは出さない
    case afterPause

    /// 予測を別のウィンドウに分ける前の設定(入力中の候補のウィンドウに予測を混ぜていた)から決める
    public init(_ display: SuggestionDisplay) {
        switch display {
        case .off: self = .off
        case .whenLiveConversionOff: self = .whenLiveConversionOff
        case .always: self = .always
        }
    }
}

/// 打ち間違いを直す基準．直した読みが本当に打とうとしたものである確率が，どれだけ高ければ直すか(ReadingCorrectionRule)
public enum CorrectionSensitivity: String, Sendable, Equatable, Codable, CaseIterable {
    /// 確かなときだけ直す
    case cautious
    case standard
    /// 少しでももっともらしければ直す
    case aggressive

    /// 直した読みが本当に打とうとしたものである確率の境目
    public struct Thresholds: Sendable, Equatable {
        /// 自動で直す
        public var apply: Double
        /// 母音・y・な行の前の「ん」を n 1 つで打った形(金融を kinyuu)を，自動で「ん」に読む
        public var applyNasal: Double
        /// 自動で直すとき，辞書での見立ても合わせた確率に求める値
        public var applySupport: Double
        /// 直さずに「もしかして」と示す
        public var suggest: Double
        /// 示すとき，辞書での見立ても合わせた確率に求める値
        public var suggestSupport: Double

        public init(apply: Double, applyNasal: Double, applySupport: Double, suggest: Double, suggestSupport: Double) {
            self.apply = apply
            self.applyNasal = applyNasal
            self.applySupport = applySupport
            self.suggest = suggest
            self.suggestSupport = suggestSupport
        }
    }

    public var thresholds: Thresholds {
        switch self {
        case .cautious: DefaultSettings.correctionThresholds.cautious
        case .standard: DefaultSettings.correctionThresholds.standard
        case .aggressive: DefaultSettings.correctionThresholds.aggressive
        }
    }
}

/// 句読点の組み合わせ
public enum PunctuationStyle: String, Sendable, Equatable, Codable, CaseIterable {
    /// 、。
    case toutenKuten
    /// ，．
    case commaPeriod
    /// 、．
    case toutenPeriod
    /// ，。
    case commaKuten

    public var comma: String {
        switch self {
        case .toutenKuten, .toutenPeriod: "、"
        case .commaPeriod, .commaKuten: "，"
        }
    }

    public var period: String {
        switch self {
        case .toutenKuten, .commaKuten: "。"
        case .commaPeriod, .toutenPeriod: "．"
        }
    }
}

/// [ ] で入れる括弧
public enum BracketStyle: String, Sendable, Equatable, Codable, CaseIterable {
    /// 「」
    case corner
    /// ［］
    case square

    public var open: String { self == .corner ? "「" : "［" }
    public var close: String { self == .corner ? "」" : "］" }
}

/// / で入れる文字
public enum SlashStyle: String, Sendable, Equatable, Codable, CaseIterable {
    /// ・
    case nakaguro
    /// ／
    case slash

    public var text: String { self == .nakaguro ? "・" : "／" }
}

/// 文字の幅
public enum CharacterWidth: String, Sendable, Equatable, Codable, CaseIterable {
    case halfwidth
    case fullwidth
}

/// 確定した候補から学ぶか
public enum LearningMode: String, Sendable, Equatable, Codable, CaseIterable {
    /// 学んで，学んだことを使う
    case enabled
    /// 学んだことは使うが，新しくは学ばない
    case readOnly
    /// 学ばず，学んだことも使わない
    case disabled
}

/// かな漢字変換に使う Zenzai モデル．xsmall のモデルが無い環境では，どれを選んでも small で変換する
public enum ZenzaiModelChoice: String, Sendable, Equatable, Codable, CaseIterable {
    /// small のモデルだけを使う．精度を優先する
    case accurate
    /// xsmall のモデルだけを使う．速さを優先する(GPU の無い環境で打っている間も Zenzai を使えるように)
    case fast
    /// 打っている間の表示は xsmall，打鍵が止まったときと変換(Space)は small で求める
    case combined
}

/// 変換に AI のモデル(Zenzai と Jinen)をいつ使うか
public enum AIUsage: String, Sendable, Equatable, Codable, CaseIterable {
    /// AI を使わない変換で決めにくい文でだけ使う(点差は DefaultSettings.settlingMargin・otherModelMargin)
    case automatic
    /// すべての文で，使えるモデルを全部使う
    case always
    /// 使わない．辞書と統計だけで変換する
    case never
}

/// 合議(ADR 0016 の案 2)に使う Jinen モデル．jinen でも変換し，読みにそろえてから Zenzai の結果と合わせる
public enum JinenModelChoice: String, Sendable, Equatable, Codable, CaseIterable {
    /// 起動のあとに 1 回だけ測った 1 文の時間で決める．速ければ small，遅ければ xsmall
    case automatic
    /// small のモデルを使う．精度を優先する
    case small
    /// xsmall のモデルを使う．速さを優先する(GPU の無い環境)
    case xsmall
    /// jinen を使わない(Zenzai だけで変換する)
    case off
}

/// 利用者が登録した語．読みと語の組で 1 語とみなし，同じ組を品詞を変えて重ねて登録しない
public struct UserDictionaryEntry: Sendable, Equatable, Codable, Hashable {
    /// 読み．ひらがなか，ローマ字・英字(「gh」「toyota」)．引くときは lookupReading にそろえる
    public var reading: String
    public var word: String
    public var wordClass: WordClass
    /// 利用者が付けたコメント(空なら無し)．候補のウィンドウで語の横に出し，押すとコメントそのものを入れる(住所など)
    public var comment: String

    public init(reading: String, word: String, wordClass: WordClass = DefaultSettings.userWordClass, comment: String = "") {
        self.reading = reading
        self.word = word
        self.wordClass = wordClass
        self.comment = comment
    }

    private enum CodingKeys: String, CodingKey {
        case reading, word, wordClass, comment
    }

    /// 品詞を書いていない語(品詞を選べるようになる前に登録した語)は固有名詞として読む．それまで固有名詞として変換エンジンに渡していたため．
    /// 知らない品詞(新しいバージョンで足した品詞)は名詞として読む
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        reading = try container.decode(String.self, forKey: .reading)
        word = try container.decode(String.self, forKey: .word)
        let name = try container.decodeIfPresent(String.self, forKey: .wordClass)
        wordClass = name.map { WordClass(rawValue: $0) ?? .noun } ?? DefaultSettings.legacyUserWordClass
        comment = try container.decodeIfPresent(String.self, forKey: .comment) ?? ""
    }

    /// コメントの無い語は comment を書かない(設定のファイルを大きくしないため)
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(reading, forKey: .reading)
        try container.encode(word, forKey: .word)
        try container.encode(wordClass, forKey: .wordClass)
        if !comment.isEmpty { try container.encode(comment, forKey: .comment) }
    }

    /// 同じ語とみなすか(読みと語が同じ)．品詞は比べない
    public func isSameWord(as other: UserDictionaryEntry) -> Bool {
        reading == other.reading && word == other.word
    }

    /// 読みはひらがな・長音か，ローマ字・英字・数字．語は空でなく，どちらも上限の長さ以内．
    /// コメントは上限の長さ以内で，タブと改行を含まない(書き出すファイルの区切りのため)
    public var isValid: Bool {
        !reading.isEmpty && !word.isEmpty
            && reading.count <= DefaultSettings.maximumUserDictionaryReadingLength
            && word.count <= DefaultSettings.maximumUserDictionaryWordLength
            && comment.count <= DefaultSettings.maximumUserDictionaryCommentLength
            && !comment.contains(where: { $0 == "\t" || $0.isNewline })
            && lookupReading != nil
    }

    /// 引くときの読み(ReadingNormalization)．ローマ字の読みは，打ったときと同じかなにする
    public var lookupReading: String? { ReadingNormalization.normalized(reading) }

    /// 読みが，かなになり切るか(変換エンジンに文の中の語として渡せるか)．
    /// かなにならない英字の残る読み(「gh」)は，読み全体が一致したときだけ候補に出す
    public var hasKanaReading: Bool {
        lookupReading.map { !$0.contains(where: \.isASCII) } ?? false
    }
}

extension UserDictionaryEntry: CustomStringConvertible, CustomDebugStringConvertible {
    // 登録した語は入力内容と同じに扱うので，ログには長さだけを出す(docs/dev/SECURITY-MODEL.md)
    public var description: String {
        "UserDictionaryEntry(readingLength: \(reading.count), wordLength: \(word.count), class: \(wordClass), commentLength: \(comment.count))"
    }
    public var debugDescription: String { description }
}

/// ユーザー辞書を編集する規則．macOS と Windows の設定の画面が共通に使う
public enum UserDictionaryEditing {
    public enum AddResult: Equatable {
        case added
        case alreadyRegistered
        case invalid
        case full
    }

    /// 前後の空白を除いて 1 語を足す．同じ読みと語がもうあれば，品詞とコメントだけを書き換える
    public static func add(reading: String, word: String, wordClass: WordClass = DefaultSettings.userWordClass, comment: String = "",
                           to entries: inout [UserDictionaryEntry]) -> AddResult {
        let entry = UserDictionaryEntry(reading: reading.trimmed, word: word.trimmed, wordClass: wordClass, comment: comment.trimmed)
        guard entry.isValid else { return .invalid }
        if let index = entries.firstIndex(where: { $0.isSameWord(as: entry) }) {
            guard entries[index] != entry else { return .alreadyRegistered }
            entries[index] = entry
            return .added
        }
        guard entries.count < DefaultSettings.maximumUserDictionaryEntries else { return .full }
        entries.append(entry)
        return .added
    }

    /// 読みと語が同じ語を除く(品詞は問わない)
    public static func remove(_ removed: some Sequence<UserDictionaryEntry>, from entries: inout [UserDictionaryEntry]) {
        let keys = Set(removed.map { Key($0) })
        entries.removeAll { keys.contains(Key($0)) }
    }

    /// 取り込んだ語を足す．形の誤った語・登録済みの語(読みと語が同じもの)・上限を超えた語は足さない．足した数を返す
    public static func merge(_ imported: [UserDictionaryEntry], into entries: inout [UserDictionaryEntry]) -> Int {
        var seen = Set(entries.map { Key($0) })
        var added = 0
        for entry in imported where entry.isValid && entries.count < DefaultSettings.maximumUserDictionaryEntries && seen.insert(Key(entry)).inserted {
            entries.append(entry)
            added += 1
        }
        return added
    }

    private struct Key: Hashable {
        let reading: String
        let word: String
        init(_ entry: UserDictionaryEntry) {
            reading = entry.reading
            word = entry.word
        }
    }
}

extension String {
    var trimmed: String {
        String(drop { $0 == " " || $0 == "\u{3000}" || $0 == "\t" }.reversed().drop { $0 == " " || $0 == "\u{3000}" || $0 == "\t" }.reversed())
    }
}
