import Foundation

/// 辞書の 1 語を，読みの文脈のデータを引く単位に割るデータ(試作)．
///
/// 変換の辞書には「必要があります」「を掴む」のように，いくつかの語がつながった項目がある．読みの文脈のデータは短い語ごとに数えたものなので，
/// 項目をそのまま引くとデータに無く，点が付かない．割り方はデータを作るときに決めておき，ここでは引くだけにする．
/// データのキーは「S，読み(カタカナ)，表記」をタブでつないだ文字列で，値は割り方の番号．よくある割り方は番号ごとに中身を持ち，
/// ほか(separateNumber)は，単位を 1 つずつ「S，読み，表記，何個目」で引く．データに無い項目は割らない
public struct WordSplitTable: Sendable {
    public enum FormatError: Error, Equatable {
        case wrongKind
    }

    /// 読みの文脈のデータを引く単位 1 つ．項目の中の位置(字)
    public struct Piece: Sendable, Equatable {
        public let surface: Range<Int>
        public let reading: Range<Int>
    }

    /// 単位 1 つの長さと，前の単位との間の字数
    private struct Unit: Sendable {
        let surfaceGap: Int
        let surfaceCount: Int
        let readingGap: Int
        let readingCount: Int
    }

    private static let separateNumber = 255
    private let table: FingerprintTable
    private let patterns: [[Piece]]
    private let units: [Unit?]

    public init(table: FingerprintTable) throws(FormatError) {
        guard table.kind == .wordSplits else { throw .wrongKind }
        self.table = table
        func value(_ key: String) -> Int? {
            table.withBytes { table.value(for: FingerprintTable.key(key.utf8), in: $0) }.map(Int.init)
        }
        patterns = (0..<Self.separateNumber).map { number in
            (0..<(value("N\t\(number)") ?? 0)).compactMap { index in
                let parts = (0..<4).compactMap { value("E\t\(number)\t\(index)\t\($0)") }
                guard parts.count == 4 else { return nil }
                return Piece(surface: parts[0]..<(parts[0] + parts[1]), reading: parts[2]..<(parts[2] + parts[3]))
            }
        }
        units = (0..<Self.separateNumber).map { number in
            let parts = (0..<4).compactMap { value("Q\t\(number)\t\($0)") }
            guard parts.count == 4 else { return nil }
            return Unit(surfaceGap: parts[0], surfaceCount: parts[1], readingGap: parts[2], readingCount: parts[3])
        }
    }

    /// 項目のキー(「S，読み，表記」まで進めたもの)の割り方．データに無ければ nil(割らない)．空なら，点を付ける語を含まない
    func pieces(for key: UInt64) -> [Piece]? {
        table.withBytes { raw in
            guard let number = table.value(for: key, in: raw).map(Int.init) else { return nil }
            if patterns.indices.contains(number) { return patterns[number] }
            var result: [Piece] = []
            var surface = 0, reading = 0
            while let unit = table.value(for: FingerprintTable.key("\t\(result.count)".utf8, after: key), in: raw).map(Int.init),
                  units.indices.contains(unit), let unit = units[unit], unit.surfaceCount > 0, unit.readingCount > 0 {
                let surfaceStart = surface + unit.surfaceGap, readingStart = reading + unit.readingGap
                surface = surfaceStart + unit.surfaceCount
                reading = readingStart + unit.readingCount
                result.append(Piece(surface: surfaceStart..<surface, reading: readingStart..<reading))
            }
            return result
        }
    }
}

extension SearchLanguageModel {
    /// 読み(reading)の range の位置にある辞書の 1 語(word)の，文脈の点と表記の出やすさの点(重みを掛ける前)．
    /// 割り方のデータにある語は単位ごとの点の合計，無い語は内容語(isContent)ならそのまま引いた点，内容語でなければ 0
    public func wordScores(of word: String, reading: [Character], range: Range<Int>, isContent: Bool,
                           cache: inout ReadingContextCache) -> (context: Double, prior: Double) {
        guard let readingContext, !range.isEmpty, range.lowerBound >= 0, range.upperBound <= reading.count else { return (0, 0) }
        if let wordSplits {
            cache.use(reading)
            let prefix = readingContext.withBytes { cache.span(range, in: readingContext, $0).split }
            if let pieces = wordSplits.pieces(for: FingerprintTable.key(word.utf8, after: prefix)) {
                let scalars = Array(word.unicodeScalars)
                var context = 0.0, prior = 0.0
                for piece in pieces where piece.surface.upperBound <= scalars.count && piece.reading.upperBound <= range.count {
                    let part = String(String.UnicodeScalarView(scalars[piece.surface]))
                    let start = range.lowerBound + piece.reading.lowerBound
                    let scores = readingScores(of: part, reading: reading, range: start..<(start + piece.reading.count), cache: &cache)
                    context += scores.context
                    prior += scores.prior
                }
                return (context, prior)
            }
        }
        return isContent ? readingScores(of: word, reading: reading, range: range, cache: &cache) : (0, 0)
    }
}
