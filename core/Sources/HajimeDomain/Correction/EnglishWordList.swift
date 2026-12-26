/// 同梱の英単語のデータ(data/english/english-words.txt)．英単語かどうかを，OS のスペルチェッカーによらず同じに答える(R-24)．
///
/// データは 1 行に「語，タブ，その語が初めて入る語彙の大きさ(SCOWL の size)」で，語のバイトの順に並んでいる(tools/english/update-words.sh が作る)．
/// 大きさの無い行(語だけ)も読める．「#」で始まる行は注記．
/// 語ごとの文字列を作らず，読んだバイトの並びを二分探索で引く(約 9 万語を，起動を遅らせずに持つため)．
/// 大文字と小文字は Hunspell と同じに扱う．小文字の語(window)は Window・WINDOW でも引け，
/// 固有名詞(Google)は小文字(google)では引けない
public struct EnglishWordList: Sendable {
    private let bytes: [UInt8]
    /// 語の行の始まりの位置(注記と空の行は除く)
    private let starts: [Int]

    private static let newline = UInt8(ascii: "\n")
    private static let tab = UInt8(ascii: "\t")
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
        line(of: word) != nil
    }

    /// word が初めて入る語彙の大きさ(SCOWL の size)．小さいほどよく使う語．データに無い語と，大きさの無い行の語は nil．
    /// 大文字と小文字は contains と同じに扱う
    public func vocabularySize(of word: String) -> Int? {
        guard let index = line(of: word) else { return nil }
        var position = starts[index]
        while position < bytes.count, bytes[position] != Self.newline, bytes[position] != Self.tab { position += 1 }
        guard position < bytes.count, bytes[position] == Self.tab else { return nil }
        var value = 0
        var digits = 0
        position += 1
        while position < bytes.count, (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(bytes[position]), digits < Self.maximumSizeDigits {
            value = value * 10 + Int(bytes[position] - UInt8(ascii: "0"))
            digits += 1
            position += 1
        }
        return digits > 0 ? value : nil
    }

    /// 大きさの桁の上限(SCOWL の size は 2 桁)．崩れた行で数が大きくなりすぎないようにする
    private static let maximumSizeDigits = 3

    /// word に当たる行の番号．word は英字だけの語
    private func line(of word: String) -> Int? {
        let typed = Array(word.utf8)
        guard typed.count >= DefaultSettings.englishTermLengthRange.lowerBound, typed.allSatisfy(Self.isLetter) else { return nil }
        if let index = lineExactly(typed) { return index }
        let lowercased = typed.map(Self.lowercased)
        guard Self.isUppercase(typed[0]) else { return nil }
        if typed.dropFirst().allSatisfy({ !Self.isUppercase($0) }) {
            // 先頭だけ大文字(Window)は，小文字の語(window)でもよい
            return lineExactly(lowercased)
        }
        guard typed.allSatisfy(Self.isUppercase) else { return nil }
        // すべて大文字(GOOGLE)は，小文字の語(window)でも固有名詞(Google)でもよい
        return lineExactly(lowercased) ?? lineExactly([typed[0]] + lowercased.dropFirst())
    }

    /// keys の綴りの誤りを直した語になりうる語(TypoCorrectionRule.accepts)が，データにあるか．
    /// 無ければ，OS のスペルチェッカーがどんな候補を返しても使わないので，時間のかかる問い合わせ(1 回 10〜60ms)をしなくてよい
    public func hasCorrection(for keys: String) -> Bool {
        guard let distance = TypoCorrectionRule.maximumDistance(from: keys), let first = keys.utf8.first, Self.isLetter(first) else { return false }
        let typed = keys.utf8.map(Self.lowercased)
        var letters = [Int](repeating: 0, count: Int(UInt8.max) + 1)
        for byte in typed { letters[Int(byte)] += 1 }
        let small = Self.lowercased(first)
        return [small - (UInt8(ascii: "a") - UInt8(ascii: "A")), small].contains { initial in
            var index = firstLine(startingWith: initial)
            while index < starts.count, bytes[starts[index]] == initial {
                let start = starts[index]
                index += 1
                // 1 字の打ち間違いで変わる字の数は 2 つまで(取り違え)なので，字の過不足が多い語は比べるまでもない
                var end = start
                var shared = 0
                while end < bytes.count, bytes[end] != Self.newline, bytes[end] != Self.tab {
                    let letter = Int(Self.lowercased(bytes[end]))
                    if letters[letter] > 0 { shared += 1 }
                    letters[letter] -= 1
                    end += 1
                }
                for position in start..<end { letters[Int(Self.lowercased(bytes[position]))] += 1 }
                let length = end - start
                guard abs(length - typed.count) <= distance, max(length, typed.count) - shared <= distance else { continue }
                if TypoCorrectionRule.accepts(String(decoding: bytes[start..<end], as: UTF8.self), for: keys) { return true }
            }
            return false
        }
    }

    /// initial で始まる最初の行の番号．無ければ，その語が入るはずの位置
    private func firstLine(startingWith initial: UInt8) -> Int {
        var low = 0
        var high = starts.count
        while low < high {
            let middle = (low + high) / 2
            if bytes[starts[middle]] < initial { low = middle + 1 } else { high = middle }
        }
        return low
    }

    private func lineExactly(_ word: [UInt8]) -> Int? {
        var low = 0
        var high = starts.count
        while low < high {
            let middle = (low + high) / 2
            switch compare(lineAt: starts[middle], with: word) {
            case 0: return middle
            case ..<0: low = middle + 1
            default: high = middle
            }
        }
        return nil
    }

    /// start から始まる行の語(タブの前まで)と word を比べる．行の語が前なら負，同じなら 0，後ろなら正
    private func compare(lineAt start: Int, with word: [UInt8]) -> Int {
        var index = 0
        while true {
            let position = start + index
            let lineEnded = position >= bytes.count || bytes[position] == Self.newline || bytes[position] == Self.tab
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
