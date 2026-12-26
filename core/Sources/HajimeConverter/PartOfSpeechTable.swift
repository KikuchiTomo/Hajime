import Foundation

/// 辞書の品詞の番号の意味．どの番号が助詞か，名詞か，文の頭と終わりかなどを，辞書ごとに持つ．
/// 品詞の番号の付け方は辞書の土台(azooKey の辞書か Mozc か)で違うので，エンジンには番号を書かず，辞書のファイルに入れた表から読む．
///
/// 表の文字の形(1 行に 1 つ．# から後ろは注)．範囲は「a-b」，いくつもあれば「,」で区切る:
///
///     begin	0
///     attaching	4-10,147-554
///     word.noun	1285
public struct PartOfSpeechTable: Sendable, Equatable {
    public typealias Ranges = [ClosedRange<Int>]

    // MARK: 格子

    /// 文の頭と終わりの品詞
    public var begin: Int
    public var end: Int
    /// 辞書に無い字に付ける品詞
    public var unknown: Int
    /// 入力のまま(カタカナ・ひらがな・英字)の候補の品詞と意味
    public var asTyped: Int
    public var asTypedMeaning: Int
    /// 意味の無い語の意味の番号
    public var noMeaning: Int
    /// 一般名詞と年の意味(特別な候補)
    public var commonNoun: Int
    public var yearMeaning: Int
    /// 文節に分けるときの付属語・接尾・接頭の品詞
    public var attaching: Ranges
    public var suffix: Ranges
    public var prefix: Ranges
    /// 学ばない語の品詞
    public var unlearned: Ranges
    /// 読みの前後の点を足す内容語の左の品詞
    public var contentWord: Ranges
    /// 読みの割合(reading-shares)を使うときの語の種類
    public var standing: Ranges
    public var shareAttaching: Ranges
    public var stem: Ranges
    public var shareNoun: Ranges
    public var host: Ranges

    // MARK: 候補の語の印

    public var particle: Ranges
    public var functionWord: Ranges
    public var noun: Ranges
    public var properNoun: Int
    public var person: Ranges
    public var organization: Int
    public var place: Int
    public var predicate: Ranges
    public var sentenceFinalParticle: Ranges
    public var conjunctiveParticle: Ranges
    public var inflectedWord: Ranges
    public var cannotModifyNoun: Ranges
    /// 数字の語の品詞
    public var number: Int
    /// 品詞の番号の最大(これより大きい番号の語は予測の終わりにしない)
    public var maximumClass: Int
    /// 予測の終わりになれない右の品詞(活用の途中の形)
    public var predictionUnusableRight: Ranges
    /// 利用者が登録した語の品詞に当たる番号(名前は WordClass の rawValue)
    public var wordClasses: [String: Int]

    public init(begin: Int, end: Int, unknown: Int, asTyped: Int, asTypedMeaning: Int, noMeaning: Int, commonNoun: Int, yearMeaning: Int,
                attaching: Ranges, suffix: Ranges, prefix: Ranges, unlearned: Ranges, contentWord: Ranges, standing: Ranges, shareAttaching: Ranges,
                stem: Ranges, shareNoun: Ranges, host: Ranges, particle: Ranges, functionWord: Ranges, noun: Ranges, properNoun: Int, person: Ranges,
                organization: Int, place: Int, predicate: Ranges, sentenceFinalParticle: Ranges, conjunctiveParticle: Ranges, inflectedWord: Ranges,
                cannotModifyNoun: Ranges, number: Int, maximumClass: Int, predictionUnusableRight: Ranges, wordClasses: [String: Int]) {
        self.begin = begin
        self.end = end
        self.unknown = unknown
        self.asTyped = asTyped
        self.asTypedMeaning = asTypedMeaning
        self.noMeaning = noMeaning
        self.commonNoun = commonNoun
        self.yearMeaning = yearMeaning
        self.attaching = attaching
        self.suffix = suffix
        self.prefix = prefix
        self.unlearned = unlearned
        self.contentWord = contentWord
        self.standing = standing
        self.shareAttaching = shareAttaching
        self.stem = stem
        self.shareNoun = shareNoun
        self.host = host
        self.particle = particle
        self.functionWord = functionWord
        self.noun = noun
        self.properNoun = properNoun
        self.person = person
        self.organization = organization
        self.place = place
        self.predicate = predicate
        self.sentenceFinalParticle = sentenceFinalParticle
        self.conjunctiveParticle = conjunctiveParticle
        self.inflectedWord = inflectedWord
        self.cannotModifyNoun = cannotModifyNoun
        self.number = number
        self.maximumClass = maximumClass
        self.predictionUnusableRight = predictionUnusableRight
        self.wordClasses = wordClasses
    }

    public enum ParseError: Error, Equatable {
        /// 読めない行(行の番号は 1 から)
        case malformedLine(Int)
        /// 無い名前
        case missing(String)
    }

    /// 表の文字から読む
    public init(text: String) throws(ParseError) {
        var numbers: [String: Int] = [:]
        var ranges: [String: Ranges] = [:]
        var words: [String: Int] = [:]
        for (index, raw) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let line = raw.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
            let columns = line.split(separator: "\t").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            if columns.isEmpty { continue }
            guard columns.count == 2, let parsed = Self.ranges(columns[1]) else { throw .malformedLine(index + 1) }
            let name = columns[0]
            if name.hasPrefix("word.") {
                guard parsed.count == 1, parsed[0].count == 1 else { throw .malformedLine(index + 1) }
                words[String(name.dropFirst(5))] = parsed[0].lowerBound
            } else {
                ranges[name] = parsed
                if parsed.count == 1, parsed[0].count == 1 { numbers[name] = parsed[0].lowerBound }
            }
        }
        func number(_ name: String) throws(ParseError) -> Int {
            guard let value = numbers[name] else { throw .missing(name) }
            return value
        }
        func set(_ name: String) throws(ParseError) -> Ranges {
            guard let value = ranges[name] else { throw .missing(name) }
            return value
        }
        self.init(begin: try number("begin"), end: try number("end"), unknown: try number("unknown"), asTyped: try number("asTyped"),
                  asTypedMeaning: try number("asTypedMeaning"), noMeaning: try number("noMeaning"), commonNoun: try number("commonNoun"),
                  yearMeaning: try number("yearMeaning"), attaching: try set("attaching"), suffix: try set("suffix"), prefix: try set("prefix"),
                  unlearned: try set("unlearned"), contentWord: try set("contentWord"), standing: try set("standing"),
                  shareAttaching: try set("shareAttaching"), stem: try set("stem"), shareNoun: try set("shareNoun"), host: try set("host"),
                  particle: try set("particle"), functionWord: try set("functionWord"), noun: try set("noun"), properNoun: try number("properNoun"),
                  person: try set("person"), organization: try number("organization"), place: try number("place"), predicate: try set("predicate"),
                  sentenceFinalParticle: try set("sentenceFinalParticle"), conjunctiveParticle: try set("conjunctiveParticle"),
                  inflectedWord: try set("inflectedWord"), cannotModifyNoun: try set("cannotModifyNoun"), number: try number("number"),
                  maximumClass: try number("maximumClass"), predictionUnusableRight: try set("predictionUnusableRight"), wordClasses: words)
    }

    /// 表の文字(init(text:) で読み直せる形)
    public var text: String {
        func format(_ ranges: Ranges) -> String {
            ranges.map { $0.count == 1 ? "\($0.lowerBound)" : "\($0.lowerBound)-\($0.upperBound)" }.joined(separator: ",")
        }
        let numbers: [(String, Int)] = [("begin", begin), ("end", end), ("unknown", unknown), ("asTyped", asTyped), ("asTypedMeaning", asTypedMeaning),
                                        ("noMeaning", noMeaning), ("commonNoun", commonNoun), ("yearMeaning", yearMeaning), ("properNoun", properNoun),
                                        ("organization", organization), ("place", place), ("number", number), ("maximumClass", maximumClass)]
        let sets: [(String, Ranges)] = [("attaching", attaching), ("suffix", suffix), ("prefix", prefix), ("unlearned", unlearned),
                                        ("contentWord", contentWord), ("standing", standing), ("shareAttaching", shareAttaching), ("stem", stem),
                                        ("shareNoun", shareNoun), ("host", host), ("particle", particle), ("functionWord", functionWord),
                                        ("noun", noun), ("person", person), ("predicate", predicate),
                                        ("sentenceFinalParticle", sentenceFinalParticle), ("conjunctiveParticle", conjunctiveParticle),
                                        ("inflectedWord", inflectedWord), ("cannotModifyNoun", cannotModifyNoun),
                                        ("predictionUnusableRight", predictionUnusableRight)]
        var lines = numbers.map { "\($0.0)\t\($0.1)" }
        lines += sets.map { "\($0.0)\t\(format($0.1))" }
        lines += wordClasses.sorted { $0.key < $1.key }.map { "word.\($0.key)\t\($0.value)" }
        return lines.joined(separator: "\n") + "\n"
    }

    /// 番号の集まりを，続いた番号ごとの範囲にする
    public static func ranges(of values: Set<Int>) -> Ranges {
        var result: Ranges = []
        for value in values.sorted() {
            if let last = result.last, last.upperBound + 1 == value {
                result[result.count - 1] = last.lowerBound...value
            } else {
                result.append(value...value)
            }
        }
        return result
    }

    /// 番号がどれかの範囲に入るか
    public static func contains(_ ranges: Ranges, _ value: Int) -> Bool {
        ranges.contains { $0.contains(value) }
    }

    /// 「4-10,147-554」の形を読む．読めなければ nil
    private static func ranges(_ text: String) -> Ranges? {
        var result: Ranges = []
        for part in text.split(separator: ",") {
            let bounds = part.split(separator: "-", omittingEmptySubsequences: false)
            guard (1...2).contains(bounds.count), let low = Int(bounds[0]), let high = Int(bounds[bounds.count - 1]), low <= high else { return nil }
            result.append(low...high)
        }
        return result.isEmpty ? nil : result
    }
}
