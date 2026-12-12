/// 直した語の片側にあるもの(文脈学習．R-33)．同じ語を次に変換したときに，同じ場面かを見分ける手がかり
public enum CorrectionNeighbor: Sendable, Equatable, Hashable {
    /// 入力の端．後ろは，助詞などのかなが DefaultSettings.correctionEdgeKanaLength 字まで続いて終わる場合も端とみる
    case edge
    /// 隣の語と，直した語とのあいだのかな．前なら「雨が」，後ろなら「を渡」．
    /// 長さは DefaultSettings.correctionNeighborLength 字まで(直した語に近い側を残す)
    case word(String)
    /// 手がかりになる語が無い(かなだけの語，記号，「は」「も」で受けた話題)
    case unclear

    /// 直した語の前にある文字から求める
    public init(before text: String) {
        guard !text.isEmpty else {
            self = .edge
            return
        }
        let characters = Array(text)
        let kana = characters.reversed().prefix(while: Self.isHiragana).count
        let word = characters.dropLast(kana).reversed().prefix(while: Self.isContent).count
        self = Self.neighbor(word: Array(characters.dropLast(kana).suffix(word)), kana: Array(characters.suffix(kana)), wordComesFirst: true)
    }

    /// 直した語の後ろにある文字から求める
    public init(after text: String) {
        let characters = Array(text)
        let kana = characters.prefix(while: Self.isHiragana).count
        let rest = characters.dropFirst(kana)
        if kana <= DefaultSettings.correctionEdgeKanaLength, rest.allSatisfy(Self.isClosing) {
            self = .edge
            return
        }
        self = Self.neighbor(word: Array(rest.prefix(while: Self.isContent)), kana: Array(characters.prefix(kana)), wordComesFirst: false)
    }

    private static func neighbor(word: [Character], kana: [Character], wordComesFirst: Bool) -> CorrectionNeighbor {
        // 「は」「も」で受けた語は文の話題で，隣の語の意味をあまり決めない(「私は」のあとは「会う」も「合う」も来る)
        guard !word.isEmpty, kana.last.map({ !topicParticles.contains($0) }) ?? true else { return .unclear }
        let room = DefaultSettings.correctionNeighborLength - kana.count
        guard room > 0 else { return .unclear }
        return .word(wordComesFirst ? String(word.suffix(room) + kana) : String(kana + word.prefix(room)))
    }

    private static let topicParticles: Set<Character> = ["は", "も"]

    static func isHiragana(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { (0x3041...0x3096).contains($0.value) }
    }

    /// 手がかりになる語の字(漢字・カタカナ・英字)．数字は，数そのものが語の意味を決めないので含めない
    private static func isContent(_ character: Character) -> Bool {
        character.isLetter && !isHiragana(character)
    }

    /// 文の終わりに付く字か(句読点・記号・空白)
    private static func isClosing(_ character: Character) -> Bool {
        !character.isLetter && !character.isNumber
    }
}

extension CorrectionNeighbor: CustomStringConvertible, CustomDebugStringConvertible {
    // 語は入力内容なので，ログには種類だけを出す
    public var description: String {
        switch self {
        case .edge: "edge"
        case .word: "word"
        case .unclear: "unclear"
        }
    }
    public var debugDescription: String { description }
}
