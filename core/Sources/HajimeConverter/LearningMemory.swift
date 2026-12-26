import Foundation

/// 確定した語の学習．覚え方は今のエンジンと同じ 3 通り(語ごと・となりあう 2 つの文節・入力の全体)で，
/// 覚えた語は変換の格子に足す(値は使った回数と読みの長さで決まる．回数が多いほど，読みが長いほどよい)
public struct LearningMemory: Sendable, Codable, Equatable {
    /// 覚えた語ひとつ
    public struct Entry: Sendable, Codable, Hashable {
        /// 読み(カタカナ)
        public var ruby: String
        public var surface: String
        public var leftClass: Int
        public var rightClass: Int
        public var meaning: Int
        /// 使った回数(上限は maximumCount)
        public var count: Int
        /// 最後に使った日(1970-01-01 からの日数)
        public var lastDay: Int

        public init(ruby: String, surface: String, leftClass: Int, rightClass: Int, meaning: Int, count: Int, lastDay: Int) {
            self.ruby = ruby
            self.surface = surface
            self.leftClass = leftClass
            self.rightClass = rightClass
            self.meaning = meaning
            self.count = count
            self.lastDay = lastDay
        }
    }

    /// 学ぶ語(確定した候補の語)
    public struct Word: Sendable, Equatable {
        public var ruby: String
        public var surface: String
        public var leftClass: Int
        public var rightClass: Int
        public var meaning: Int

        public init(ruby: String, surface: String, leftClass: Int, rightClass: Int, meaning: Int) {
            self.ruby = ruby
            self.surface = surface
            self.leftClass = leftClass
            self.rightClass = rightClass
            self.meaning = meaning
        }
    }

    /// 学習の決まり
    public struct Rules: Sendable {
        /// 語ごとには覚えない語の左の品詞(助詞・助動詞・接頭詞・接尾の名詞・記号・文の始まりと終わり)
        public var unlearnedClasses: [ClosedRange<Int>]
        /// 文節の決まり(となりあう 2 つの文節を覚えるため)
        public var clauses: LatticeConverter.ClauseRules
        /// 文節の意味の番号を，その語の番号に替える語か(意味の番号がある語)
        public var noMeaning: Int
        public var maximumCount: Int

        public init(unlearnedClasses: [ClosedRange<Int>], clauses: LatticeConverter.ClauseRules, noMeaning: Int, maximumCount: Int) {
            self.unlearnedClasses = unlearnedClasses
            self.clauses = clauses
            self.noMeaning = noMeaning
            self.maximumCount = maximumCount
        }
    }

    private struct Key: Hashable, Codable {
        var ruby: String
        var surface: String
        var leftClass: Int
        var rightClass: Int
    }

    private var entries: [Key: Entry] = [:]

    public init() {}

    public init(entries: [Entry]) {
        for entry in entries {
            self.entries[Key(ruby: entry.ruby, surface: entry.surface, leftClass: entry.leftClass, rightClass: entry.rightClass)] = entry
        }
    }

    public var all: [Entry] { entries.values.sorted { ($0.ruby, $0.surface, $0.leftClass, $0.rightClass) < ($1.ruby, $1.surface, $1.leftClass, $1.rightClass) } }

    public var isEmpty: Bool { entries.isEmpty }

    /// 覚えた語の値(今のエンジンの学習の値と同じ式)．回数が上限なら −1 − 4 / 読みの長さ，1 回ならそれより約 3 低い
    public static func value(count: Int, rubyCount: Int, maximumCount: Int) -> Float {
        let rest = 1 - Double(count) / Double(maximumCount)
        return Float(-1 - 4 / Double(max(rubyCount, 1)) - 3 * rest * rest * rest)
    }

    /// 確定した語の並びを学ぶ．語ごと(学ばない品詞を除く)と，となりあう 2 つの文節と，2 語以上なら全体を覚える
    public mutating func learn(_ words: [Word], rules: Rules, today: Int) {
        for word in words where !rules.unlearnedClasses.contains(where: { $0.contains(word.leftClass) }) {
            memorize(word, rules: rules, today: today)
        }
        guard words.count > 1 else { return }
        // 文節に分け，となりあう 2 つをつないで覚える
        var clauses: [Word] = []
        for word in words {
            if let last = clauses.last, !rules.clauses.startsClause(leftClass: word.leftClass, after: last.rightClass) {
                clauses[clauses.count - 1].surface += word.surface
                clauses[clauses.count - 1].ruby += word.ruby
                clauses[clauses.count - 1].rightClass = word.rightClass
                if word.meaning != rules.noMeaning { clauses[clauses.count - 1].meaning = word.meaning }
            } else {
                clauses.append(word)
            }
        }
        for (first, second) in zip(clauses, clauses.dropFirst()) {
            memorize(Word(ruby: first.ruby + second.ruby, surface: first.surface + second.surface, leftClass: first.leftClass,
                          rightClass: second.rightClass, meaning: second.meaning), rules: rules, today: today)
        }
        // 全体
        if let first = words.first, let last = words.last {
            memorize(Word(ruby: words.map(\.ruby).joined(), surface: words.map(\.surface).joined(), leftClass: first.leftClass,
                          rightClass: last.rightClass, meaning: last.meaning), rules: rules, today: today)
        }
    }

    private mutating func memorize(_ word: Word, rules: Rules, today: Int) {
        guard !word.ruby.isEmpty, !word.surface.isEmpty, !word.surface.contains("\t"), !word.ruby.contains("\t") else { return }
        let key = Key(ruby: word.ruby, surface: word.surface, leftClass: word.leftClass, rightClass: word.rightClass)
        if var found = entries[key] {
            found.count = min(found.count + 1, rules.maximumCount)
            found.lastDay = today
            entries[key] = found
        } else {
            entries[key] = Entry(ruby: word.ruby, surface: word.surface, leftClass: word.leftClass, rightClass: word.rightClass, meaning: word.meaning,
                                 count: 1, lastDay: today)
        }
    }

    /// 表記と読みが同じ語を忘れる(語の区切りや品詞が違うものもまとめて)
    public mutating func forget(ruby: String, surface: String) {
        entries = entries.filter { !($0.key.ruby == ruby && $0.key.surface == surface) }
    }

    public mutating func removeAll() {
        entries = [:]
    }

    /// 変換の格子に足す語
    public func extraWords(maximumCount: Int) -> [ExtraWord] {
        entries.values.map { entry in
            ExtraWord(ruby: entry.ruby, surface: entry.surface, leftClass: entry.leftClass, rightClass: entry.rightClass, meaning: entry.meaning,
                      value: Self.value(count: entry.count, rubyCount: entry.ruby.count, maximumCount: maximumCount), kind: .learned)
        }
    }

    // Codable は覚えた語の並びとして書く(読みの順)
    public init(from decoder: any Decoder) throws {
        self.init(entries: try [Entry](from: decoder))
    }

    public func encode(to encoder: any Encoder) throws {
        try all.encode(to: encoder)
    }
}
