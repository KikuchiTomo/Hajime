/// 辞書の外から格子に足す語(学習した語・ユーザー辞書の語)．読みはカタカナ．値は大きいほどよい(コストはその符号を変えたもの)
public struct ExtraWord: Sendable, Hashable, Codable {
    public enum Kind: String, Sendable, Hashable, Codable {
        case learned
        case userDictionary
    }

    public var ruby: String
    public var surface: String
    public var leftClass: Int
    public var rightClass: Int
    /// 意味の番号(無ければ -1)
    public var meaning: Int
    public var value: Float
    public var kind: Kind

    public init(ruby: String, surface: String, leftClass: Int, rightClass: Int, meaning: Int, value: Float, kind: Kind) {
        self.ruby = ruby
        self.surface = surface
        self.leftClass = leftClass
        self.rightClass = rightClass
        self.meaning = meaning
        self.value = value
        self.kind = kind
    }
}

/// 足す語を読みで引く表
public struct ExtraWords: Sendable {
    private var byReading: [[UInt16]: [ExtraWord]] = [:]
    /// 読みの長さ(UTF-16)の上限
    private var maximumLength = 0

    public static let empty = ExtraWords([])

    public init(_ words: [ExtraWord]) {
        for word in words {
            let key = Array(word.ruby.utf16)
            guard !key.isEmpty, !word.surface.isEmpty else { continue }
            byReading[key, default: []].append(word)
            maximumLength = max(maximumLength, key.count)
        }
    }

    public var isEmpty: Bool { byReading.isEmpty }

    /// 読み(カタカナの UTF-16)の start から始まる語を，読みの長さごとに
    func matches(_ input: [UInt16], from start: Int) -> [(length: Int, words: [ExtraWord])] {
        guard !byReading.isEmpty, start < input.count else { return [] }
        var result: [(length: Int, words: [ExtraWord])] = []
        for length in 1...min(maximumLength, input.count - start) {
            if let words = byReading[Array(input[start..<(start + length)])] { result.append((length, words)) }
        }
        return result
    }
}
