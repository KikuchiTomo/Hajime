/// 同梱の英単語のデータ(data/english/english-words.txt)．英単語かどうかを，OS のスペルチェッカーによらず同じに答える(R-24)．
///
/// データは 1 行に 1 語で，バイトの順に並んでいる(tools/english/update-words.sh が作る)．「#」で始まる行は注記．
/// 語ごとの文字列を作らず，読んだバイトの並びを二分探索で引く(約 9 万語を，起動を遅らせずに持つため)．
/// 大文字と小文字は Hunspell と同じに扱う．小文字の語(window)は Window・WINDOW でも引け，
/// 固有名詞(Google)は小文字(google)では引けない
public struct EnglishWordList: Sendable {
    private let bytes: [UInt8]
    /// 語の行の始まりの位置(注記と空の行は除く)
    private let starts: [Int]

    private static let newline = UInt8(ascii: "\n")
    private static let comment = UInt8(ascii: "#")

    public init(bytes: [UInt8]) {
        var starts: [Int] = []
        var start = 0
        while start < bytes.count {
            let end = bytes[start...].firstIndex(of: Self.newline) ?? bytes.count
            if end > start, bytes[start] != Self.comment { starts.append(start) }
            start = end + 1
        }
        self.bytes = bytes
        self.starts = starts
    }

    public var isEmpty: Bool { starts.isEmpty }
    public var count: Int { starts.count }

    /// word がデータの語か．word は英字だけの語
    public func contains(_ word: String) -> Bool {
        let typed = Array(word.utf8)
        guard typed.count >= DefaultSettings.englishTermLengthRange.lowerBound, typed.allSatisfy(Self.isLetter) else { return false }
        if containsExactly(typed) { return true }
        let lowercased = typed.map(Self.lowercased)
        guard Self.isUppercase(typed[0]) else { return false }
        if typed.dropFirst().allSatisfy({ !Self.isUppercase($0) }) {
            // 先頭だけ大文字(Window)は，小文字の語(window)でもよい
            return containsExactly(lowercased)
        }
        guard typed.allSatisfy(Self.isUppercase) else { return false }
        // すべて大文字(GOOGLE)は，小文字の語(window)でも固有名詞(Google)でもよい
        return containsExactly(lowercased) || containsExactly([typed[0]] + lowercased.dropFirst())
    }

    private func containsExactly(_ word: [UInt8]) -> Bool {
        var low = 0
        var high = starts.count
        while low < high {
            let middle = (low + high) / 2
            switch compare(lineAt: starts[middle], with: word) {
            case 0: return true
            case ..<0: low = middle + 1
            default: high = middle
            }
        }
        return false
    }

    /// start から始まる行の語と word を比べる．行の語が前なら負，同じなら 0，後ろなら正
    private func compare(lineAt start: Int, with word: [UInt8]) -> Int {
        var index = 0
        while true {
            let position = start + index
            let lineEnded = position >= bytes.count || bytes[position] == Self.newline
            let wordEnded = index >= word.count
            if lineEnded || wordEnded { return lineEnded ? (wordEnded ? 0 : -1) : 1 }
            if bytes[position] != word[index] { return bytes[position] < word[index] ? -1 : 1 }
            index += 1
        }
    }

    private static func isUppercase(_ byte: UInt8) -> Bool { (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(byte) }
    private static func isLetter(_ byte: UInt8) -> Bool { isUppercase(byte) || (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte) }
    private static func lowercased(_ byte: UInt8) -> UInt8 { isUppercase(byte) ? byte + (UInt8(ascii: "a") - UInt8(ascii: "A")) : byte }
}
