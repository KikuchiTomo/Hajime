import Foundation
import HajimeApplication
import HajimeConverter
import HajimeDomain
#if AzooKey
import KanaKanjiConverterModuleWithDefaultDictionary
#endif

/// 確定済みの文字の読みを，同梱の辞書から求める(再変換．OS が読みを教えない Linux と，MS-IME の日本語の解析が使えない Windows)．
///
/// 表記の索引(SurfaceIndex)の語を並べ，語の値と語のつながりの値(辞書の接続の値)の和が高い順に読みを出す．
/// 前の文字が分かれば，それもつないで求め，そのときの読みを第 1 とする(「3」のあとの「月」，「その」のあとの「君」)
@MainActor
public final class SurfaceReader: SurfaceReadingLookup {
    /// そのまま読みに入れる記号
    nonisolated static let symbols = "、。，．・「」『』（）！？"
    private let index: SurfaceIndex
    /// 語のつながりの値(前の語の右の品詞，次の語の左の品詞 → 値．大きいほどよい)．辞書の接続の値
    private let connection: (Int, Int) -> Float
    /// 索引の語の品詞の番号の意味(文の始まりと終わり・数・一般名詞と，語の印)．索引と接続の値を作った辞書の品詞の表
    private let marks: PartOfSpeechMarks

    /// 索引のファイルが無いか，形が合わなければ nil
    /// - Parameters:
    ///   - connection: 語のつながりの値(辞書の接続の値)
    ///   - marks: 索引と接続の値を作った辞書の品詞の番号の意味
    convenience init?(indexFile: URL, connection: @escaping (Int, Int) -> Float, marks: PartOfSpeechMarks) {
        guard let data = try? Data(contentsOf: indexFile, options: LanguageModelFile.readingOptions), let index = SurfaceIndex(data: data) else { return nil }
        self.init(index: index, connection: connection, marks: marks)
    }

    init(index: SurfaceIndex, connection: @escaping (Int, Int) -> Float, marks: PartOfSpeechMarks) {
        self.index = index
        self.connection = connection
        self.marks = marks
    }

    #if AzooKey
    /// 語のつながりの値を azooKey の形の辞書から引く．変換のスレッドと分けるため，変換器とは別に持つ(使った品詞の行だけを読む)
    public convenience init?(indexFile: URL, dictionaryDirectory: URL) {
        let store = DicdataStore(dictionaryURL: dictionaryDirectory)
        self.init(indexFile: indexFile, connection: { Float(store.getCCValue($0, $1)) }, marks: .azooKey)
    }

    convenience init(index: SurfaceIndex, dictionaryDirectory: URL) {
        let store = DicdataStore(dictionaryURL: dictionaryDirectory)
        self.init(index: index, connection: { Float(store.getCCValue($0, $1)) }, marks: .azooKey)
    }
    #endif

    public func readings(of text: String, after preceding: String) -> [SurfaceReading] {
        let limit = DefaultSettings.surfaceReadingLimit
        let characters = Array(text)
        guard !characters.isEmpty, characters.count <= DefaultSettings.maximumReconversionLength else { return [] }
        var paths = self.paths(of: characters, skippingUnknown: false, limit: DefaultSettings.surfaceReadingPool)
        guard let best = paths.first else { return [] }
        let leading = Array(preceding.suffix(DefaultSettings.surfaceReadingContextLength))
        if !leading.isEmpty, paths.count > 1 {
            // 前の文字とつないだ文の読みの終わりが，選んだ文字の読みのどれかと合えば，それを第 1 にする(いちばん長く合うもの)
            let whole = self.paths(of: leading + characters, skippingUnknown: true, limit: DefaultSettings.surfaceReadingPool)
            for sentence in whole {
                let matching = paths.indices.filter { sentence.reading.hasSuffix(paths[$0].reading) }
                guard let chosen = matching.max(by: { paths[$0].reading.count < paths[$1].reading.count }) else { continue }
                paths.insert(paths.remove(at: chosen), at: 0)
                break
            }
        }
        // 第 1 の読みのほかは，点数の差が小さいものだけを出す(まず選ばない読みの候補を並べない)
        return paths.enumerated().filter { $0.offset == 0 || best.score - $0.element.score <= DefaultSettings.surfaceReadingMargin }
            .prefix(limit).map { SurfaceReading(reading: $0.element.reading, words: words(of: $0.element.pieces, in: characters)) }
    }

    private struct Piece {
        var range: Range<Int>
        /// ひらがなの読み(英数字と記号はそのまま)
        var reading: String
        var leftID: Int
        var rightID: Int
        var value: Float
    }

    private struct Path {
        var score: Float
        var reading: String
        var rightID: Int
        var pieces: [Piece]
    }

    private struct State: Hashable {
        var rightID: Int
        var reading: String
    }

    /// 文字の並びの読みを，点数の高い順に limit 個まで．読めない字があれば空(skippingUnknown なら，その字を読みなしで飛ばす)
    private func paths(of characters: [Character], skippingUnknown: Bool, limit: Int) -> [Path] {
        let keys = characters.map(Self.key)
        var ends: [[State: Path]] = Array(repeating: [:], count: keys.count + 1)
        ends[0] = [State(rightID: marks.table.begin, reading: ""): Path(score: 0, reading: "", rightID: marks.table.begin, pieces: [])]
        for start in keys.indices where !ends[start].isEmpty {
            let kept = Self.best(ends[start], count: DefaultSettings.surfaceReadingBeam)
            ends[start] = [:]
            for piece in pieces(from: start, keys: keys, characters: characters, skippingUnknown: skippingUnknown) {
                for path in kept {
                    let score = path.score + piece.value + connection(path.rightID, piece.leftID)
                    let state = State(rightID: piece.rightID, reading: path.reading + piece.reading)
                    if let other = ends[piece.range.upperBound][state], other.score >= score { continue }
                    ends[piece.range.upperBound][state] = Path(score: score, reading: state.reading, rightID: piece.rightID, pieces: path.pieces + [piece])
                }
            }
        }
        var readings: [State: Path] = [:]
        for var path in ends[keys.count].values {
            path.score += connection(path.rightID, marks.table.end)
            let state = State(rightID: marks.table.end, reading: path.reading)
            if let other = readings[state], other.score >= path.score { continue }
            readings[state] = path
        }
        return Self.best(readings, count: limit)
    }

    /// 点数の高い順．同じ点数なら読みの順(いつも同じ結果にする)
    private static func best(_ paths: [State: Path], count: Int) -> [Path] {
        Array(paths.values.sorted { ($0.score, $1.reading, $1.rightID) > ($1.score, $0.reading, $0.rightID) }.prefix(count))
    }

    private func pieces(from start: Int, keys: [Character], characters: [Character], skippingUnknown: Bool) -> [Piece] {
        var result: [Piece] = []
        for end in (start + 1)...min(start + SurfaceIndex.maximumSurface, keys.count) {
            for word in index.words(surface: String(keys[start..<end])) {
                result.append(Piece(range: start..<end, reading: KanaWidth.hiragana(from: word.reading), leftID: Int(word.leftID), rightID: Int(word.rightID), value: word.value))
            }
        }
        // カタカナ・英字・数字の続きは 1 つの名詞とみなす
        let kind = Kind(keys[start])
        if let kind, kind != .hiragana {
            var end = start + 1
            while end < keys.count, Kind(keys[end]) == kind { end += 1 }
            let id = kind == .digit ? marks.table.number : marks.table.commonNoun
            result.append(Piece(range: start..<end, reading: KanaWidth.hiragana(from: String(keys[start..<end])), leftID: id, rightID: id,
                                value: DefaultSettings.surfaceReadingRunValue))
        } else if kind == .hiragana || Self.symbols.contains(keys[start]) {
            // 辞書に無いかなと記号は 1 字ずつ読む
            result.append(Piece(range: start..<start + 1, reading: String(keys[start]), leftID: marks.table.commonNoun, rightID: marks.table.commonNoun,
                                value: DefaultSettings.surfaceReadingUnknownValue))
        } else if skippingUnknown {
            result.append(Piece(range: start..<start + 1, reading: "", leftID: marks.table.commonNoun, rightID: marks.table.commonNoun,
                                value: DefaultSettings.surfaceReadingUnknownValue))
        }
        return result
    }

    private enum Kind {
        case hiragana, katakana, latin, digit

        init?(_ character: Character) {
            guard let scalar = character.unicodeScalars.first?.value else { return nil }
            switch scalar {
            case 0x3041...0x3096: self = .hiragana
            case 0x30a1...0x30f6, 0x30fc: self = .katakana
            case 0x41...0x5a, 0x61...0x7a: self = .latin
            case 0x30...0x39: self = .digit
            default: return nil
            }
        }
    }

    /// 辞書を引く字．全角の英数字は半角に，半角カタカナは全角にする．ほかの字はそのまま
    private static func key(of character: Character) -> Character {
        if let scalar = character.unicodeScalars.first, (0xff66...0xff9d).contains(scalar.value) {
            return String(character).precomposedStringWithCompatibilityMapping.first ?? character
        }
        guard let scalar = character.unicodeScalars.first, character.unicodeScalars.count == 1,
              (0xff10...0xff19).contains(scalar.value) || (0xff21...0xff3a).contains(scalar.value) || (0xff41...0xff5a).contains(scalar.value),
              let half = Unicode.Scalar(scalar.value - 0xfee0) else { return character }
        return Character(half)
    }

    /// 文節に分けるための語の並び．表記は選んだ文字のまま
    private func words(of pieces: [Piece], in characters: [Character]) -> [HajimeDomain.Candidate.Word] {
        pieces.map { piece in
            marks.word(text: String(characters[piece.range]), ruby: KanaWidth.katakana(from: piece.reading), leftClass: piece.leftID,
                       rightClass: piece.rightID)
        }
    }
}
