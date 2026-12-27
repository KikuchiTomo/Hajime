/// GGUF の語彙(tokenizer.ggml.model = llama．SentencePiece の形)から作る語の分け方．
///
/// llama.cpp の llama_tokenize(llama-vocab.cpp の SPM)と同じトークンの並びを出す:
/// 1. 特別なトークンを先に切り出す(tokenizer_st_partition)．parse_special が偽なら，切り出すのは利用者の定めたトークン(型 4)だけ
/// 2. 残りの文字列ごとに，空白を「▁」にし，UTF-8 の 1 文字ずつに分けてから，語彙にある 2 つの並びを点数の高い順・左から順に結ぶ
/// 3. 語彙に無い文字はバイトのトークン(<0xXX>)にする
/// 比べはすべてバイトで行う(Swift の String の比べは正規化を通すので使わない)．
public struct SentencePieceTokenizer: Sendable {
    /// トークンの種類(GGUF の tokenizer.ggml.token_type)
    public enum Kind: Int32, Sendable {
        case undefined = 0
        case normal = 1
        case unknown = 2
        case control = 3
        case userDefined = 4
        case unused = 5
        case byte = 6
    }

    /// トークンの文字列(バイト)
    public let pieces: [[UInt8]]
    public let kinds: [Kind]
    public let scores: [Float]
    public let bosToken: Int32
    public let eosToken: Int32
    public let unknownToken: Int32
    /// 先頭に BOS を付けるか(tokenizer.ggml.add_bos_token．無ければ SPM の既定の真)
    public let addsBOS: Bool
    /// 末尾に EOS を付けるか(tokenizer.ggml.add_eos_token)
    public let addsEOS: Bool
    /// 特別なトークンの後ろ(と先頭)の文字列に空白を前置きするか(tokenizer.ggml.add_space_prefix．無ければ真)
    public let addsSpacePrefix: Bool

    private let tokenOfPiece: [[UInt8]: Int32]
    /// 先に切り出す特別なトークン(制御・未知・利用者の定めたもの)．長い順
    private let specialTokens: [Int32]

    public var vocabularySize: Int { pieces.count }

    public init(file: GGUFFile) throws(InferenceError) {
        guard file["tokenizer.ggml.model"]?.text == "llama" else {
            throw .unsupportedModel("語の分け方が llama(SentencePiece)ではない")
        }
        guard let tokenValues = file["tokenizer.ggml.tokens"]?.elements else { throw .malformed("語彙が無い") }
        var pieces: [[UInt8]] = []
        pieces.reserveCapacity(tokenValues.count)
        for (index, value) in tokenValues.enumerated() {
            guard let bytes = value.bytes else { throw .malformed("語彙が文字列でない") }
            // llama.cpp と同じく，空のトークンは名前を付けて区別する
            pieces.append(bytes.isEmpty ? Array("[EMPTY_\(index)]".utf8) : bytes)
        }
        let count = pieces.count
        var scores = [Float](repeating: 0, count: count)
        if let values = file["tokenizer.ggml.scores"]?.elements {
            guard values.count >= count else { throw .malformed("点数の数が足りない") }
            for index in 0..<count { scores[index] = Float(values[index].number ?? 0) }
        }
        var kinds = [Kind](repeating: .normal, count: count)
        if let values = file["tokenizer.ggml.token_type"]?.elements {
            guard values.count >= count else { throw .malformed("種類の数が足りない") }
            for index in 0..<count {
                kinds[index] = values[index].integer.flatMap { Kind(rawValue: Int32(truncatingIfNeeded: $0)) } ?? .undefined
            }
        }
        func token(_ key: String, default value: Int32) -> Int32 {
            file[key]?.integer.map { Int32(truncatingIfNeeded: $0) } ?? value
        }
        self.init(pieces: pieces, kinds: kinds, scores: scores,
                  bosToken: token("tokenizer.ggml.bos_token_id", default: 1),
                  eosToken: token("tokenizer.ggml.eos_token_id", default: 2),
                  unknownToken: token("tokenizer.ggml.unknown_token_id", default: 0),
                  addsBOS: file["tokenizer.ggml.add_bos_token"]?.boolValue ?? true,
                  addsEOS: file["tokenizer.ggml.add_eos_token"]?.boolValue ?? false,
                  addsSpacePrefix: file["tokenizer.ggml.add_space_prefix"]?.boolValue ?? true)
    }

    public init(pieces: [[UInt8]], kinds: [Kind], scores: [Float], bosToken: Int32, eosToken: Int32, unknownToken: Int32,
                addsBOS: Bool, addsEOS: Bool, addsSpacePrefix: Bool) {
        self.pieces = pieces
        self.kinds = kinds
        self.scores = scores
        self.bosToken = bosToken
        self.eosToken = eosToken
        self.unknownToken = unknownToken
        self.addsBOS = addsBOS
        self.addsEOS = addsEOS
        self.addsSpacePrefix = addsSpacePrefix
        var table: [[UInt8]: Int32] = [:]
        table.reserveCapacity(pieces.count)
        // 同じ文字列が 2 つあれば後のものを使う(llama.cpp の token_to_id と同じ)
        for (index, piece) in pieces.enumerated() { table[piece] = Int32(index) }
        tokenOfPiece = table
        // 長い順に並べる．同じ長さは番号の順(llama.cpp は安定でない並べ替えなので，同じ長さで重なる 2 つがあると結果が違いうる)
        specialTokens = (0..<pieces.count)
            .filter { [.control, .userDefined, .unknown].contains(kinds[$0]) }
            .map { Int32($0) }
            .sorted { pieces[Int($0)].count > pieces[Int($1)].count || (pieces[Int($0)].count == pieces[Int($1)].count && $0 < $1) }
    }

    /// 文字列の番号．無ければ nil
    public func token(of piece: [UInt8]) -> Int32? { tokenOfPiece[piece] }

    /// 文字列をトークンにする(llama_tokenize と同じ)
    /// - Parameters:
    ///   - addSpecial: モデルの決まりに従って BOS・EOS を付ける(llama_tokenize の add_special)
    ///   - parseSpecial: 制御のトークン(<s> など)の文字列もトークンとして切り出す(llama_tokenize の parse_special)
    public func tokenize(_ text: String, addSpecial: Bool, parseSpecial: Bool) -> [Int32] {
        tokenize(bytes: Array(text.utf8), addSpecial: addSpecial, parseSpecial: parseSpecial)
    }

    public func tokenize(bytes: [UInt8], addSpecial: Bool, parseSpecial: Bool) -> [Int32] {
        var output: [Int32] = []
        if addSpecial && addsBOS { output.append(bosToken) }
        var isPreviousSpecial = true
        for fragment in partition(bytes, parseSpecial: parseSpecial) {
            switch fragment {
            case .token(let token):
                output.append(token)
                isPreviousSpecial = true
            case .text(let range):
                var text: [UInt8] = []
                text.reserveCapacity(range.count + 3)
                if addsSpacePrefix && isPreviousSpecial { text.append(0x20) }
                text.append(contentsOf: bytes[range])
                var session = MergeSession(tokenizer: self, text: escapingWhitespace(text))
                session.tokenize(into: &output)
                isPreviousSpecial = false
            }
        }
        if addSpecial && addsEOS { output.append(eosToken) }
        return output
    }

    /// トークンを文字列(バイト)に戻す(llama_token_to_piece の special = false と同じ)
    public func bytes(of token: Int32) -> [UInt8] {
        guard token >= 0, Int(token) < pieces.count else { return [] }
        let piece = pieces[Int(token)]
        switch kinds[Int(token)] {
        case .normal:
            return unescapingWhitespace(piece)
        case .unknown:
            // 「▅」(U+2585)
            return [0xE2, 0x96, 0x85]
        case .byte:
            return byteValue(of: piece).map { [$0] } ?? []
        case .userDefined:
            return piece
        case .control, .unused, .undefined:
            return []
        }
    }

    public func decode(_ tokens: [Int32]) -> String {
        String(decoding: tokens.flatMap { bytes(of: $0) }, as: UTF8.self)
    }

    // MARK: - 特別なトークンの切り出し

    enum Fragment: Equatable {
        case text(Range<Int>)
        case token(Int32)
    }

    /// llama.cpp の tokenizer_st_partition と同じ順で，特別なトークンを切り出す
    func partition(_ bytes: [UInt8], parseSpecial: Bool) -> [Fragment] {
        guard !bytes.isEmpty else { return [] }
        var fragments: [Fragment] = [.text(0..<bytes.count)]
        for special in specialTokens {
            let kind = kinds[Int(special)]
            if !parseSpecial && (kind == .control || kind == .unknown) { continue }
            let needle = pieces[Int(special)]
            var next: [Fragment] = []
            next.reserveCapacity(fragments.count)
            for fragment in fragments {
                guard case .text(var range) = fragment else {
                    next.append(fragment)
                    continue
                }
                while let match = firstIndex(of: needle, in: bytes, range: range) {
                    if match > range.lowerBound { next.append(.text(range.lowerBound..<match)) }
                    next.append(.token(special))
                    range = (match + needle.count)..<range.upperBound
                }
                if !range.isEmpty { next.append(.text(range)) }
            }
            fragments = next
        }
        return fragments
    }

    private func firstIndex(of needle: [UInt8], in bytes: [UInt8], range: Range<Int>) -> Int? {
        guard !needle.isEmpty, range.count >= needle.count else { return nil }
        let first = needle[0]
        var index = range.lowerBound
        let last = range.upperBound - needle.count
        while index <= last {
            if bytes[index] == first {
                var matches = true
                for offset in 1..<needle.count where bytes[index + offset] != needle[offset] {
                    matches = false
                    break
                }
                if matches { return index }
            }
            index += 1
        }
        return nil
    }

    // MARK: - 空白とバイト

    private func escapingWhitespace(_ text: [UInt8]) -> [UInt8] {
        guard text.contains(0x20) else { return text }
        var result: [UInt8] = []
        result.reserveCapacity(text.count + 8)
        for byte in text {
            if byte == 0x20 { result.append(contentsOf: [0xE2, 0x96, 0x81]) } else { result.append(byte) }
        }
        return result
    }

    private func unescapingWhitespace(_ text: [UInt8]) -> [UInt8] {
        var result: [UInt8] = []
        result.reserveCapacity(text.count)
        var index = 0
        while index < text.count {
            if index + 2 < text.count, text[index] == 0xE2, text[index + 1] == 0x96, text[index + 2] == 0x81 {
                result.append(0x20)
                index += 3
            } else {
                result.append(text[index])
                index += 1
            }
        }
        return result
    }

    /// 「<0xXX>」の値
    private func byteValue(of piece: [UInt8]) -> UInt8? {
        guard piece.count == 6, piece[0] == 0x3C, piece[1] == 0x30, piece[2] == 0x78, piece[5] == 0x3E else { return nil }
        func digit(_ byte: UInt8) -> UInt8? {
            switch byte {
            case 0x30...0x39: byte - 0x30
            case 0x41...0x46: byte - 0x41 + 10
            case 0x61...0x66: byte - 0x61 + 10
            default: nil
            }
        }
        guard let high = digit(piece[3]), let low = digit(piece[4]) else { return nil }
        return high << 4 | low
    }

    /// バイトのトークン(llama.cpp の byte_to_token)．「<0xXX>」が無ければ 1 バイトの文字列を探す．
    /// それも無ければ llama.cpp は例外で止まるので，ここでは未知のトークンにする
    func byteToken(_ byte: UInt8) -> Int32 {
        let hex = Array("0123456789ABCDEF".utf8)
        if let token = tokenOfPiece[[0x3C, 0x30, 0x78, hex[Int(byte >> 4)], hex[Int(byte & 15)], 0x3E]] { return token }
        return tokenOfPiece[[byte]] ?? unknownToken
    }
}

/// 1 つの文字列の分割(llama.cpp の llm_tokenizer_spm_session)
private struct MergeSession {
    struct Symbol {
        var previous: Int
        var next: Int
        var start: Int
        var length: Int
    }

    struct Bigram {
        var left: Int
        var right: Int
        var score: Float
        var size: Int

        /// 先に取り出すものか(点数の高いもの，同じなら左のもの)
        func precedes(_ other: Bigram) -> Bool {
            score > other.score || (score == other.score && left < other.left)
        }
    }

    let tokenizer: SentencePieceTokenizer
    let text: [UInt8]
    var symbols: [Symbol] = []
    var queue: [Bigram] = []
    /// 結んだ並びの文字列から，結んだ左右の記号の番号(llama.cpp の rev_merge．後から書いたもので上書きする)
    var reverseMerges: [[UInt8]: (Int, Int)] = [:]

    init(tokenizer: SentencePieceTokenizer, text: [UInt8]) {
        self.tokenizer = tokenizer
        self.text = text
    }

    mutating func tokenize(into output: inout [Int32]) {
        guard !text.isEmpty else { return }
        var offset = 0
        var index = 0
        while offset < text.count {
            let length = min(Self.utf8Length(text[offset]), text.count - offset)
            symbols.append(Symbol(previous: index - 1, next: offset + length == text.count ? -1 : index + 1, start: offset, length: length))
            offset += length
            index += 1
        }
        for index in 1..<max(symbols.count, 1) { addBigram(left: index - 1, right: index) }
        while let bigram = pop() {
            let leftLength = symbols[bigram.left].length
            let rightLength = symbols[bigram.right].length
            // どちらかがもう結ばれていれば飛ばす
            if leftLength == 0 || rightLength == 0 || leftLength + rightLength != bigram.size { continue }
            symbols[bigram.left].length += rightLength
            symbols[bigram.right].length = 0
            let next = symbols[bigram.right].next
            symbols[bigram.left].next = next
            if next >= 0 { symbols[next].previous = bigram.left }
            addBigram(left: symbols[bigram.left].previous, right: bigram.left)
            addBigram(left: bigram.left, right: symbols[bigram.left].next)
        }
        var index2 = 0
        while index2 != -1 {
            resegment(index2, into: &output)
            index2 = symbols[index2].next
        }
    }

    private static func utf8Length(_ byte: UInt8) -> Int {
        let table = [1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 2, 2, 3, 4]
        return table[Int(byte >> 4)]
    }

    private func bytes(_ symbol: Symbol) -> [UInt8] {
        Array(text[symbol.start..<(symbol.start + symbol.length)])
    }

    private mutating func resegment(_ index: Int, into output: inout [Int32]) {
        let symbol = symbols[index]
        let piece = bytes(symbol)
        if let token = tokenizer.token(of: piece) {
            output.append(token)
            return
        }
        guard let (left, right) = reverseMerges[piece] else {
            for byte in piece { output.append(tokenizer.byteToken(byte)) }
            return
        }
        resegment(left, into: &output)
        resegment(right, into: &output)
    }

    private mutating func addBigram(left: Int, right: Int) {
        guard left >= 0, right >= 0 else { return }
        let start = symbols[left].start
        let size = symbols[left].length + symbols[right].length
        let piece = Array(text[start..<(start + size)])
        guard let token = tokenizer.token(of: piece), Int(token) < tokenizer.vocabularySize else { return }
        push(Bigram(left: left, right: right, score: tokenizer.scores[Int(token)], size: size))
        reverseMerges[piece] = (left, right)
    }

    // 二分ヒープ(先頭が最も先に取り出すもの)

    private mutating func push(_ bigram: Bigram) {
        queue.append(bigram)
        var child = queue.count - 1
        while child > 0 {
            let parent = (child - 1) / 2
            guard queue[child].precedes(queue[parent]) else { break }
            queue.swapAt(child, parent)
            child = parent
        }
    }

    private mutating func pop() -> Bigram? {
        guard let top = queue.first else { return nil }
        let last = queue.removeLast()
        if !queue.isEmpty {
            queue[0] = last
            var parent = 0
            while true {
                let left = parent * 2 + 1
                let right = left + 1
                var best = parent
                if left < queue.count, queue[left].precedes(queue[best]) { best = left }
                if right < queue.count, queue[right].precedes(queue[best]) { best = right }
                if best == parent { break }
                queue.swapAt(parent, best)
                parent = best
            }
        }
        return top
    }
}
