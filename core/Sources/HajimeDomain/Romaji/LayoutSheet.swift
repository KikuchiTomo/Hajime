/// 同梱の配列の表を，短い書式で書いたもの．1 行が「面 キー セル…」で，キーの並びの 1 文字ずつに，空白で区切ったセルを順に当てる．
///
/// 面
/// - 「.」単打，「S」Shift を押しながら，「L」「R」設定の親指キーの左・右と同時，「L=」「R=」親指キーを押しているあいだ続く連続シフト
/// - 「_」スペースを押しているあいだ(「_v」は，さらに v と一緒)
/// - 「+k」k と同時，「+as」a・s と同時，「>dk」d か k を先に打つ(前置シフト)
/// - 「~h」h との相互シフト，「*f」f との相互シフトで，f を押しているあいだ続く文字にも効くもの(「*df」は d と f の両方)
///
/// セルは行の出力(ChordOutput)．キーは JIS キーボードの刻印
struct LayoutSheet {
    let rules: [ChordRule]

    init(_ text: String) {
        rules = text.split(separator: "\n").flatMap(Self.rules(of:))
    }

    private static func rules(of line: Substring) -> [ChordRule] {
        let columns = line.split(separator: " ")
        guard columns.count >= 3 else { return [] }
        let plane = columns[0], cells = columns.dropFirst(2)
        return zip(columns[1], cells).flatMap { key, cell in rules(plane: plane, key: String(key), output: String(cell)) }
    }

    private static func rules(plane: Substring, key: String, output: String) -> [ChordRule] {
        let others = plane.dropFirst().map { String($0) }
        func rule(_ keys: [String], _ kind: ChordRule.Kind) -> [ChordRule] { [ChordRule(keys: keys, kind: kind, output: output)] }
        return switch plane {
        case ".": rule([key], .simultaneous)
        case "S": rule([ChordLayout.shiftName, key], .held)
        case "L": rule([key, ChordLayout.leftThumbName], .simultaneous)
        case "R": rule([key, ChordLayout.rightThumbName], .simultaneous)
        case "L=": rule([ChordLayout.leftThumbName, key], .sustained)
        case "R=": rule([ChordLayout.rightThumbName, key], .sustained)
        default:
            switch plane.first {
            case "_": rule([ChordLayout.spaceName] + others + [key], .held)
            case "+": rule(others + [key], .simultaneous)
            case ">": others.flatMap { rule([$0, key], .prefix) }
            case "~": rule(others + [key], .mutual)
            case "*": rule(others + [key], .mutualShift)
            default: []
            }
        }
    }
}
