import Foundation
import HajimeDomain

/// 読み全体を，辞書の語でなく決まった書き方に直す候補(和暦と西暦・桁区切り・時刻・U+ の字・版・メールアドレス)．
/// 頭の語の並びの決まった位置(CandidateAssembly.Settings.specialIndex)に入る
public struct SpecialCandidates: Sendable {
    public struct Settings: Sendable {
        /// 候補の値(大きいほどよい)
        public var westernYearValue: Float
        public var eraYearValue: Float
        public var alternativeEraYearValue: Float
        public var numberValue: Float
        public var characterValue: Float
        public var versionValue: Float
        public var emailValue: Float
        public var emailWithoutNameValue: Float
        /// 品詞と意味の番号(固有名詞・一般名詞・一般・年)
        public var properNounClass: Int
        public var commonNounClass: Int
        public var generalMeaning: Int
        public var yearMeaning: Int
        /// アプリの版(「ばーじょん」の候補．nil なら出さない)
        public var versionString: String?
        /// メールアドレスの @ のあとに続ける候補(よく使う順)
        public var emailDomains: [String]

        public init(westernYearValue: Float, eraYearValue: Float, alternativeEraYearValue: Float, numberValue: Float, characterValue: Float,
                    versionValue: Float, emailValue: Float, emailWithoutNameValue: Float, properNounClass: Int, commonNounClass: Int,
                    generalMeaning: Int, yearMeaning: Int, versionString: String?, emailDomains: [String]) {
            self.westernYearValue = westernYearValue
            self.eraYearValue = eraYearValue
            self.alternativeEraYearValue = alternativeEraYearValue
            self.numberValue = numberValue
            self.characterValue = characterValue
            self.versionValue = versionValue
            self.emailValue = emailValue
            self.emailWithoutNameValue = emailWithoutNameValue
            self.properNounClass = properNounClass
            self.commonNounClass = commonNounClass
            self.generalMeaning = generalMeaning
            self.yearMeaning = yearMeaning
            self.versionString = versionString
            self.emailDomains = emailDomains
        }
    }

    /// 元号と，その元年の西暦(新しい順)
    struct Era: Sendable {
        var name: String
        /// 読み(カタカナ)
        var ruby: String
        var firstYear: Int
    }

    static let eras: [Era] = [
        Era(name: "令和", ruby: "レイワ", firstYear: 2019),
        Era(name: "平成", ruby: "ヘイセイ", firstYear: 1989),
        Era(name: "昭和", ruby: "ショウワ", firstYear: 1926),
        Era(name: "大正", ruby: "タイショウ", firstYear: 1912),
        Era(name: "明治", ruby: "メイジ", firstYear: 1868),
    ]
    /// 明治元年の前の元号(明治元年の言い換え)
    static let beforeMeiji = (name: "慶應", lastYear: 1868)

    public var settings: Settings

    public init(settings: Settings) {
        self.settings = settings
    }

    /// 読み(ひらがな・数字・記号)の特別な候補
    public func candidates(for reading: String) -> [ConvertedCandidate] {
        let ruby = String(String.UnicodeScalarView(CandidateAssembly.katakana(reading)))
        let length = reading.unicodeScalars.count
        func candidate(_ text: String, value: Float, leftClass: Int, meaning: Int) -> ConvertedCandidate {
            ConvertedCandidate(text: text, value: value, readingCount: length,
                               words: [ConvertedWord(surface: text, ruby: ruby, leftClass: leftClass, rightClass: leftClass, meaning: meaning, value: value)],
                               kind: .special)
        }
        var result: [ConvertedCandidate] = []
        if let year = Self.westernYear(ofEraReading: ruby) {
            result.append(candidate("\(year)年", value: settings.westernYearValue, leftClass: settings.properNounClass, meaning: settings.generalMeaning))
        }
        for (index, text) in Self.eraYears(ofWesternReading: ruby).enumerated() {
            result.append(candidate(text, value: index == 0 ? settings.eraYearValue : settings.alternativeEraYearValue, leftClass: settings.commonNounClass,
                                    meaning: settings.yearMeaning))
        }
        if let text = Self.digitGrouped(reading) {
            result.append(candidate(text, value: settings.numberValue, leftClass: settings.properNounClass, meaning: settings.generalMeaning))
        }
        if let text = Self.time(reading) {
            result.append(candidate(text, value: settings.numberValue, leftClass: settings.properNounClass, meaning: settings.generalMeaning))
        }
        if let text = Self.character(ofCode: reading) {
            result.append(candidate(text, value: settings.characterValue, leftClass: settings.properNounClass, meaning: settings.generalMeaning))
        }
        if ruby == "バージョン", let version = settings.versionString {
            result.append(candidate(version, value: settings.versionValue, leftClass: settings.properNounClass, meaning: settings.generalMeaning))
        }
        result += emailAddresses(reading).map { candidate($0.text, value: $0.value, leftClass: settings.properNounClass, meaning: settings.generalMeaning) }
        return result
    }

    /// 「れいわはちねん」ではなく数字を打った「れいわ8ねん」・「へいせいがんねん」→ 西暦の年
    static func westernYear(ofEraReading ruby: String) -> Int? {
        guard ruby.hasSuffix("ネン") else { return nil }
        let body = ruby.dropLast(2)
        for era in eras where body.hasPrefix(era.ruby) {
            let number = body.dropFirst(era.ruby.count)
            if number == "ガン" { return era.firstYear }
            // 1 桁か 2 桁の数字だけ
            guard (1...2).contains(number.count), let year = Int(number), year > 0 else { return nil }
            return era.firstYear + year - 1
        }
        return nil
    }

    /// 「2019ねん」→ その年の和暦(元年なら前の元号の年も)
    static func eraYears(ofWesternReading ruby: String) -> [String] {
        guard ruby.hasSuffix("ネン") else { return [] }
        let digits = ruby.dropLast(2)
        guard digits.count == 4, digits.allSatisfy({ $0.isASCII && $0.isNumber }), let year = Int(digits) else { return [] }
        guard let index = eras.firstIndex(where: { year >= $0.firstYear }) else { return [] }
        let era = eras[index]
        let number = year - era.firstYear + 1
        guard number == 1 else { return ["\(era.name)\(number)年"] }
        // 改元の年は，前の元号のその年も
        if index + 1 < eras.count {
            let previous = eras[index + 1]
            return ["\(era.name)元年", "\(previous.name)\(year - previous.firstYear + 1)年"]
        }
        return ["\(era.name)元年", "\(beforeMeiji.name)4年"]
    }

    /// 4 桁以上の数(負の数・小数も)を 3 桁ごとに区切る
    static func digitGrouped(_ reading: String) -> String? {
        var text = Substring(reading)
        let negative = text.first == "-"
        if negative { text = text.dropFirst() }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }), parts[0].count > 3 else { return nil }
        var grouped = ""
        for (index, digit) in parts[0].enumerated() {
            if index > 0, (parts[0].count - index) % 3 == 0 { grouped.append(",") }
            grouped.append(digit)
        }
        return (negative ? "-" : "") + grouped + (parts.count == 2 ? "." + parts[1] : "")
    }

    /// 3 桁(9:59 まで)か 4 桁(24:59 まで)の数を時刻にする
    static func time(_ reading: String) -> String? {
        guard reading.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        switch reading.count {
        case 3:
            guard let hour = Int(reading.prefix(1)), let minute = Int(reading.suffix(2)), minute < 60 else { return nil }
            return "\(hour):" + String(format: "%02d", minute)
        case 4:
            guard let hour = Int(reading.prefix(2)), let minute = Int(reading.suffix(2)), hour <= 24, minute < 60 else { return nil }
            return String(format: "%02d:%02d", hour, minute)
        default:
            return nil
        }
    }

    /// 「u+3042」「U3042」→ その字
    static func character(ofCode reading: String) -> String? {
        for prefix in ["u+", "U+", "u", "U"] where reading.hasPrefix(prefix) {
            let hex = reading.dropFirst(prefix.count)
            guard !hex.isEmpty, hex.count <= 6, let value = UInt32(hex, radix: 16), let scalar = Unicode.Scalar(value) else { continue }
            return String(scalar)
        }
        return nil
    }

    /// @ を含む入力の，よく使うドメインを続けたメールアドレス(@ の前は英数字と記号だけ)
    func emailAddresses(_ reading: String) -> [(text: String, value: Float)] {
        guard let at = reading.lastIndex(of: "@") else { return [] }
        let name = reading[..<at]
        let typed = reading[reading.index(after: at)...]
        guard name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "._-+".contains($0)) }) else { return [] }
        let base = name.isEmpty ? settings.emailWithoutNameValue : settings.emailValue
        return settings.emailDomains.enumerated().compactMap { index, domain in
            domain.hasPrefix(typed) ? (String(name) + "@" + domain, base - Float(index)) : nil
        }
    }
}
