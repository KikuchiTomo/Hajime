import Foundation

/// 文字 n-gram の言語モデル．文のもっともらしさ(対数)を，文字のつながりの統計から求める．
///
/// 辞書の語のコストと品詞のつながりだけでは選べない同音の語(「学校に遅れる」と「学校に送れる」)を，
/// 前後の文字とのつながりで選ぶために使う．語の区切りに頼らないので，どの候補の文字列にも同じ基準で点が付く．
///
/// ファイルの形は 3 つある(どれもリトルエンディアン)．同梱する言語モデルは，直前の 2 字が同じ並びを近くに集めた GroupedSequenceTable の形
/// (知らない文字の点と下がるときの点は，ヘッダーの vocabulary と backoff に入れる)で，HJLM2 は文脈を別に渡す試しのデータや前の版，HJLM1 は試しに作ったデータを読むために残してある．
/// - HJLM1: 印 8 バイト「HJLM1」，次数 UInt32，項目の数 UInt32，知らない文字の点 Float32，短い並びに下がるときの点 Float32，
///   並びのハッシュ(FNV-1a 64 ビット．昇順)UInt64 × 項目の数，条件付き確率の対数 Float32 × 項目の数
/// - HJLM2: 印 8 バイト「HJLM2」，次数，項目の数，知らない文字の点，下がるときの点，区画の数 UInt32，指紋のビット数 UInt32，
///   点の最小値 Float32，点の刻み幅 Float32，区画の先頭位置 UInt32 ×(区画の数 + 1)，項目 5 バイト × 項目の数．
///   区画はハッシュの上位 32 ビットで決め，項目は「ハッシュの下位のビット(指紋)，丸めた点」を 40 ビットに詰めた値を区画の中で昇順に並べる．
///   ハッシュそのものは持たないので，データに無い並びでも，同じ区画に同じ指紋があればその点が付く(まれ)
public struct CharacterNGramModel: Sendable {
    public enum FormatError: Error { case invalid }

    public let order: Int
    /// ファイルの中身．配列に写さず，マップしたまま引く(73MB のデータを起動のたびに読み直さない．メモリも OS のページキャッシュと共有する)
    private let data: Data
    private let count: Int
    private let unknown: Float
    private let backoff: Float
    /// HJLM2 の区画の数．HJLM1 は 0
    private let bucketCount: Int
    private let fingerprintBits: Int
    private let minimum: Float
    private let step: Float
    /// 直前の 2 字ごとに集めた形．ほかの形なら nil
    private let grouped: GroupedSequenceTable?

    private static let magic: [UInt8] = Array("HJLM1".utf8) + [0, 0, 0]
    private static let compactMagic: [UInt8] = Array("HJLM2".utf8) + [0, 0, 0]
    private static let headerSize = 24
    private static let compactHeaderSize = 40
    private static let fingerprintBitsRange = 16...32
    private static let entrySize = 5
    private static let entryBits = 40
    static let start: Unicode.Scalar = "^"
    private static let end: Unicode.Scalar = "$"

    /// - Parameter checksOrder: HJLM1 の並びが昇順かを，全部の項目を読んで確かめるか．ハッシュを確かめたファイルでは確かめない
    ///   (ファイルのまま引くデータの全体を読むと，使わない所までメモリーに載る)
    public init(data: Data, checksOrder: Bool = true) throws {
        if let grouped = try? GroupedSequenceTable(data: data) {
            self.grouped = grouped
            self.data = data
            order = grouped.order
            unknown = Float(grouped.vocabulary)
            backoff = Float(grouped.backoff)
            count = 0
            bucketCount = 0
            fingerprintBits = 0
            minimum = 0
            step = 0
            return
        }
        grouped = nil
        guard data.count >= Self.headerSize else { throw FormatError.invalid }
        func read<T>(_ offset: Int, as type: T.Type) -> T { data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: type) } }
        func number(_ offset: Int) -> Int { Int(UInt32(littleEndian: read(offset, as: UInt32.self))) }
        func float(_ offset: Int) -> Float { Float(bitPattern: UInt32(littleEndian: read(offset, as: UInt32.self))) }
        let order = number(8), count = number(12)
        guard (1...8).contains(order) else { throw FormatError.invalid }
        self.order = order
        self.count = count
        unknown = float(16)
        backoff = float(20)
        self.data = data
        let magic = Array(data.prefix(8))
        if magic == Self.compactMagic {
            guard data.count >= Self.compactHeaderSize else { throw FormatError.invalid }
            let bucketCount = number(24), fingerprintBits = number(28)
            guard bucketCount >= 1, Self.fingerprintBitsRange.contains(fingerprintBits),
                  data.count == Self.compactHeaderSize + (bucketCount + 1) * 4 + count * Self.entrySize else { throw FormatError.invalid }
            self.bucketCount = bucketCount
            self.fingerprintBits = fingerprintBits
            minimum = float(32)
            step = float(36)
            guard minimum.isFinite, step.isFinite, step >= 0 else { throw FormatError.invalid }
            // 区画の先頭位置は 0 から項目の数まで，減らずに並ぶ
            var monotonic = number(Self.compactHeaderSize) == 0 && number(Self.compactHeaderSize + bucketCount * 4) == count
            data.withUnsafeBytes { bytes in
                var previous: UInt32 = 0
                for index in 0...bucketCount where monotonic {
                    let offset = UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: Self.compactHeaderSize + index * 4, as: UInt32.self))
                    if offset < previous { monotonic = false }
                    previous = offset
                }
            }
            guard monotonic else { throw FormatError.invalid }
            return
        }
        guard magic == Self.magic, data.count == Self.headerSize + count * 12 else { throw FormatError.invalid }
        bucketCount = 0
        fingerprintBits = 0
        minimum = 0
        step = 0
        guard checksOrder else { return }
        var sorted = true
        data.withUnsafeBytes { bytes in
            var previous: UInt64 = 0
            for index in 0..<count {
                let key = UInt64(littleEndian: bytes.loadUnaligned(fromByteOffset: Self.headerSize + index * 8, as: UInt64.self))
                if index > 0, key <= previous { sorted = false; break }
                previous = key
            }
        }
        guard sorted else { throw FormatError.invalid }
    }

    /// 文のもっともらしさ(自然対数)．長い並びがデータに無ければ，短い並びに下げて点を引く
    /// - Parameter leftContext: 文の前にある文字．並びの履歴にだけ使い，点は数えない(末尾の「次数 − 1」文字まで)．空なら文の始まりとして扱う
    /// - Parameter countsEnd: 文の終わりの点を足すか．打っている途中の文は続きがあるので，足さない
    public func logProbability(of text: String, after leftContext: String = "", countsEnd: Bool = true) -> Float {
        logProbability(of: text.unicodeScalars, after: leftContext.unicodeScalars.suffix(order - 1), countsEnd: countsEnd)
    }

    /// 文字の並びで渡す版(探索の中で何度も呼ぶので，文字列を作らずに済ませる)．history は末尾の「次数 − 1」文字までを使う
    public func logProbability(of text: some Sequence<Unicode.Scalar>, after history: some Collection<Unicode.Scalar>, countsEnd: Bool) -> Float {
        var scalars = Array(repeating: Self.start, count: order - 1)
        scalars.reserveCapacity(order * 2 + text.underestimatedCount)
        scalars.append(contentsOf: history.suffix(order - 1))
        let first = scalars.count
        scalars.append(contentsOf: text)
        if countsEnd { scalars.append(Self.end) }
        var total: Float = 0
        data.withUnsafeBytes { bytes in
            scalars.withUnsafeBufferPointer { buffer in
                for position in first..<buffer.count {
                    total += term(ofLastIn: UnsafeBufferPointer(rebasing: buffer[(position - order + 1)...position]), in: bytes)
                }
            }
        }
        return total
    }

    /// 並び(window)の最後の文字の点．window は最後の文字までの「次数」個の文字(足りない分は文の始まりの印で埋めてある)．
    /// 長い並びがデータに無ければ，短い並びに下げて点を引く
    func term(ofLastIn window: UnsafeBufferPointer<Unicode.Scalar>, in bytes: UnsafeRawBufferPointer) -> Float {
        var penalty: Float = 0
        if let grouped {
            let found = grouped.longest(in: window, bytes)
            for _ in (found?.length ?? 0)..<window.count { penalty += backoff }
            return (found?.value ?? unknown) + penalty
        }
        for length in stride(from: window.count, through: 1, by: -1) {
            if let value = value(for: Self.hash(window[(window.count - length)...]), in: bytes) { return value + penalty }
            penalty += backoff
        }
        return unknown + penalty
    }

    func withBytes<T>(_ body: (UnsafeRawBufferPointer) -> T) -> T {
        data.withUnsafeBytes(body)
    }

    /// 文字列のすぐあとに，渡した文字のどれかが来るもっともらしさ(自然対数)．
    /// そこで文や句が終わるかを見るために使う(「学」のあとより「学ぶ」のあとのほうが，句点や読点が来やすい)
    /// - Parameter leftContext: 前にある文字．末尾の「次数 − 1」文字までを並びの履歴に使う
    /// - Returns: 文字ごとの確率を足したものの対数．characters が空なら 0
    public func logProbability(ofAny characters: some Sequence<Character>, after leftContext: String) -> Float {
        let values = characters.map { logProbability(of: String($0), after: leftContext, countsEnd: false) }
        guard let highest = values.max() else { return 0 }
        return highest + log(values.reduce(Float(0)) { $0 + exp($1 - highest) })
    }

    private func value(for key: UInt64, in bytes: UnsafeRawBufferPointer) -> Float? {
        bucketCount > 0 ? compactValue(for: key, in: bytes) : sortedValue(for: key, in: bytes)
    }

    /// HJLM2: ハッシュの上位 32 ビットで区画を決め，区画の中から同じ指紋の項目を探す
    private func compactValue(for key: UInt64, in bytes: UnsafeRawBufferPointer) -> Float? {
        let bucket = Int(((key >> 32) * UInt64(bucketCount)) >> 32)
        let offsets = Self.compactHeaderSize + bucket * 4
        let low = Int(UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: offsets, as: UInt32.self)))
        let high = Int(UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: offsets + 4, as: UInt32.self)))
        let entries = Self.compactHeaderSize + (bucketCount + 1) * 4
        let valueBits = UInt64(Self.entryBits - fingerprintBits)
        let fingerprint = key & ((1 << UInt64(fingerprintBits)) - 1)
        for index in low..<high {
            let offset = entries + index * Self.entrySize
            let entry = UInt64(UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self))) | UInt64(bytes[offset + 4]) << 32
            let found = entry >> valueBits
            if found == fingerprint { return minimum + step * Float(entry & ((1 << valueBits) - 1)) }
            if found > fingerprint { break }
        }
        return nil
    }

    /// HJLM1: 昇順のキーを二分探索で引く
    private func sortedValue(for key: UInt64, in bytes: UnsafeRawBufferPointer) -> Float? {
        var low = 0, high = count
        while low < high {
            let middle = (low + high) / 2
            let candidate = UInt64(littleEndian: bytes.loadUnaligned(fromByteOffset: Self.headerSize + middle * 8, as: UInt64.self))
            if candidate < key { low = middle + 1 } else { high = middle }
        }
        guard low < count,
              UInt64(littleEndian: bytes.loadUnaligned(fromByteOffset: Self.headerSize + low * 8, as: UInt64.self)) == key else { return nil }
        return Float(bitPattern: UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: Self.headerSize + count * 8 + low * 4, as: UInt32.self)))
    }

    /// 並びの長さと UTF-8 のバイト列の FNV-1a(64 ビット)．データを作る道具(tools/language-model)と同じ計算にする
    static func hash(_ scalars: some Collection<Unicode.Scalar>) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        func mix(_ byte: UInt8) { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        mix(UInt8(scalars.count))
        for scalar in scalars { UTF8.encode(scalar, into: mix) }
        return hash
    }
}
