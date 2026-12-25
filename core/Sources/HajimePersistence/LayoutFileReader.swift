import Foundation
import HajimeDomain

/// 配列の表のファイルを読む(形式は LayoutImport の説明)
public enum LayoutFileReader {
    /// 段ごとのキーの刻印(JIS キーボード)．左から順
    static let rows: [[String]] = ["1234567890-^¥", "qwertyuiop@[", "asdfghjkl;:]", "zxcvbnm,./_"].map { row in
        row.map { String($0) }
    }

    /// ファイルを読む．外から来るファイルなので大きさに上限を設ける(docs/dev/SECURITY-MODEL.md)．
    /// 文字コードは，BOM 付きの UTF-16 と UTF-8，どちらでもなければ Shift_JIS(やまぶき R と DvorakJ の配列ファイルに多い)
    public static func read(from url: URL) throws -> LayoutImport {
        let data: Data
        do {
            data = try ProtectedFile.read(from: url, maximumBytes: DefaultSettings.maximumRuleListFileBytes)
        } catch let error as ProtectedFile.TooLarge {
            throw RuleListFile.FileError.fileTooLarge(maximumBytes: error.maximumBytes)
        }
        guard let text = UserDictionaryFile.decode(data) ?? String(data: data, encoding: .shiftJIS) else { throw RuleListFile.FileError.notText }
        return read(text)
    }

    public static func read(_ text: String) -> LayoutImport {
        var scalars = Substring(text).unicodeScalars
        if scalars.first == "\u{FEFF}" { scalars.removeFirst() }
        let text = String(scalars)
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        let meaningful = lines.filter { !$0.isEmpty }
        if meaningful.first?.hasPrefix("# hajime-chord") == true { return readChord(lines) }
        if meaningful.contains(where: isYamabukiSection) { return readYamabuki(lines) }
        if meaningful.contains(where: isDvorakJLine) { return readDvorakJ(text) }
        var result = LayoutImport(format: .romajiTable)
        result.romajiRows = RuleListFile.parse(text, readsNext: true)
        return result
    }

    // MARK: 出力

    /// 全角の英数・記号を半角にする
    static func halfwidth(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { scalar in
            (0xFF01...0xFF5E).contains(scalar.value) ? Unicode.Scalar(scalar.value - 0xFEE0) ?? scalar : scalar
        }))
    }

    /// 1 つのキーが出す文字列．ローマ字(英小文字)は標準の表でかなにする．かなにならなければ理由を返す
    static func output(of cell: String) -> Result<String, LayoutImport.Reason> {
        let cell = cell.trimmingCharacters(in: .whitespaces)
        let isCommand = cell.contains("{") || cell.contains("}") || cell.contains("\\") || cell.hasPrefix("^")
        if isCommand || (cell.hasPrefix("+") && cell.count > 1) { return .failure(.unsupportedOutput) }
        if cell.count == 1, "左右上下入消逃空英全半".contains(cell) { return .failure(.unsupportedOutput) }
        let plain = halfwidth(cell)
        if plain.allSatisfy({ $0.isASCII && $0.isLetter }) {
            return RomajiTable.standard.kana(fromRomaji: plain.lowercased()).map(Result.success) ?? .failure(.unfinishedRomaji)
        }
        guard !cell.isEmpty, cell.count <= DefaultSettings.maximumChordOutputLength else { return .failure(.malformedRow) }
        return .success(cell)
    }

    // MARK: 同時打鍵の表(Hajime IME)

    private static func readChord(_ lines: [String]) -> LayoutImport {
        var result = LayoutImport(format: .chord)
        // 「#」だけのキー(「#<タブ>出力」の行)は行として読む．それ以外の「#」で始まる行はコメント
        for line in lines where !line.isEmpty && (!line.hasPrefix("#") || line.hasPrefix("#\t")) {
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard columns.count >= 2, let rule = chordRule(keys: columns[0], output: columns[1]), rule.isValid else {
                result.skip(.malformedRow)
                continue
            }
            result.chordRules.append(rule)
        }
        return result
    }

    /// キーの欄を読む．名前は，親指キーの名前(space・henkan・muhenkan・thumbL・thumbR)か，記号を含む 1 文字．
    /// 区切りの「+」「>」「&」「=」もキーの文字になるので，名前と区切りを交互に読む(「++a」は + と a の同時打鍵)
    private static func chordRule(keys: String, output: String) -> ChordRule? {
        var names: [String] = []
        var separator: Character?
        var rest = Substring(keys)
        while !rest.isEmpty {
            let name: Substring
            if let first = rest.first, first.isLetter, let special = specialNames.first(where: { rest.hasPrefix($0) }) {
                name = rest.prefix(special.count)
            } else {
                name = rest.prefix(1)
            }
            names.append(String(name))
            rest = rest.dropFirst(name.count)
            guard let next = rest.first else { break }
            guard "+>&=".contains(next), separator == nil || separator == next else { return nil }
            separator = next
            rest = rest.dropFirst()
            if rest.isEmpty { return nil }
        }
        guard names.allSatisfy(ChordLayout.isValidKeyName) else { return nil }
        switch separator {
        case nil: return names.count == 1 ? ChordRule(keys: names, output: output) : nil
        case "+": return ChordRule(keys: names, kind: .simultaneous, output: output)
        case ">": return ChordRule(keys: names, kind: .prefix, output: output)
        case "&": return ChordRule(keys: names, kind: .held, output: output)
        default: return ChordRule(keys: names, kind: .sustained, output: output)
        }
    }

    /// 長い名前から当てる(henkan と muhenkan のように，ほかの名前を含むものはない)
    private static let specialNames = ["muhenkan", "henkan", "space", ChordLayout.leftThumbName, ChordLayout.rightThumbName]

    /// 同時打鍵の表(Hajime IME)に書き出す内容．読み込み(readChord)で同じ行に戻る
    public static func chordText(for rules: [ChordRule]) -> String {
        let rows = rules.filter(\.isValid).map { rule in
            let separator = switch rule.kind {
            case .simultaneous: "+"
            case .prefix: ">"
            case .held: "&"
            case .sustained: "="
            }
            return "\(rule.keys.joined(separator: separator))\t\(rule.output)"
        }
        return (["# hajime-chord"] + rows).joined(separator: "\n") + "\n"
    }

    // MARK: やまぶき R

    private static func isYamabukiSection(_ line: String) -> Bool {
        line.hasPrefix("[") && line.hasSuffix("]") && (line.contains("ローマ字") || line.contains("英数")) && line.count > 2
    }

    private enum YamabukiPlane {
        case plain, left, right
    }

    private static func readYamabuki(_ lines: [String]) -> LayoutImport {
        var result = LayoutImport(format: .yamabuki)
        var plane: YamabukiPlane?
        var isSkipped = false
        var rowIndex = 0
        for line in lines where !line.isEmpty && !line.hasPrefix(";") {
            if line.hasPrefix("[") && line.hasSuffix("]") {
                let name = String(line.dropFirst().dropLast())
                rowIndex = 0
                isSkipped = false
                plane = nil
                if name.contains("ローマ字") {
                    if name.contains("小指") { isSkipped = true } else if name.contains("左親指") { plane = .left }
                    else if name.contains("右親指") { plane = .right } else if name.contains("シフト無し") || name.contains("シフトなし") { plane = .plain }
                    else { isSkipped = true }
                } else {
                    isSkipped = true
                }
                continue
            }
            let cells = splitCells(line)
            defer { rowIndex += 1 }
            let used = cells.filter { !$0.isEmpty && $0 != "無" }.count
            guard let plane, !isSkipped else {
                result.skip(.unsupportedSection, used)
                continue
            }
            guard rowIndex < rows.count else {
                result.skip(.unknownKey, used)
                continue
            }
            for (column, cell) in cells.enumerated() where !cell.isEmpty && cell != "無" {
                guard column < rows[rowIndex].count else {
                    result.skip(.unknownKey)
                    continue
                }
                let key = rows[rowIndex][column]
                switch output(of: cell) {
                case .failure(let reason): result.skip(reason)
                case .success(let text):
                    let keys: [String] = switch plane {
                    case .plain: [key]
                    case .left: [key, ChordLayout.leftThumbName]
                    case .right: [key, ChordLayout.rightThumbName]
                    }
                    result.chordRules.append(ChordRule(keys: keys, output: text))
                }
            }
        }
        return result
    }

    /// コンマで区切る．「'」で囲んだ中のコンマは区切りにしない．囲みは外す
    static func splitCells(_ line: String) -> [String] {
        var cells: [String] = []
        var current = ""
        var quoted = false
        for character in line {
            if character == "'" {
                quoted.toggle()
            } else if character == ",", !quoted {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(character)
            }
        }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }

    // MARK: DvorakJ

    /// DvorakJ の注釈(/* ... */)か，表の見出し(「[」「{f}[」)の行か．
    /// 「[」や「/*」を出すローマ字の表の行(「x<タブ>[」)を取り違えないよう，タブのある行とコメントの行は見ない
    private static func isDvorakJLine(_ line: String) -> Bool {
        guard !line.contains("\t"), !line.hasPrefix("#") else { return false }
        return line.contains("/*") || line == "[" || (line.hasSuffix("[") && !line.hasPrefix("["))
    }

    private static func readDvorakJ(_ text: String) -> LayoutImport {
        var result = LayoutImport(format: .dvorakJ)
        // 「/* ... */」の注釈を除く
        var body = ""
        var rest = Substring(text)
        while let start = rest.range(of: "/*") {
            body += rest[..<start.lowerBound]
            guard let end = rest[start.upperBound...].range(of: "*/") else {
                rest = ""
                break
            }
            rest = rest[end.upperBound...]
        }
        body += rest
        var header: String?
        var rowIndex = 0
        for raw in body.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            guard let current = header else {
                if line.hasSuffix("[") {
                    header = String(line.dropLast()).trimmingCharacters(in: .whitespaces)
                    rowIndex = 0
                }
                continue
            }
            if line == "]" {
                header = nil
                continue
            }
            let cells = line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            defer { rowIndex += 1 }
            readDvorakJRow(cells, header: current, rowIndex: rowIndex, into: &result)
        }
        return result
    }

    private static func readDvorakJRow(_ cells: [String], header: String, rowIndex: Int, into result: inout LayoutImport) {
        let used = cells.filter { !$0.isEmpty }.count
        if header.hasPrefix("-option-input") { return }
        // 先に打つキー．「{f}」の 1 つだけを読む(「{f}{-}」のように続くものは読まない)
        var first: String?
        if !header.isEmpty {
            if header.hasPrefix("-") || header.hasPrefix("(") {
                result.skip(.unsupportedSection, used)
                return
            }
            let sequences = header.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard sequences.count == 1, sequences[0].hasPrefix("{"), sequences[0].hasSuffix("}"), sequences[0].dropFirst().dropLast().count == 1,
                  !sequences[0].dropFirst().dropLast().contains("{"), !sequences[0].dropFirst().dropLast().contains("}") else {
                result.skip(.unsupportedSection, used)
                return
            }
            first = String(sequences[0].dropFirst().dropLast()).lowercased()
            guard ChordLayout.isValidKeyName(first ?? "") else {
                result.skip(.unsupportedSection, used)
                return
            }
        }
        guard rowIndex < rows.count else {
            result.skip(.unknownKey, used)
            return
        }
        for (column, cell) in cells.enumerated() where !cell.isEmpty {
            guard column < rows[rowIndex].count else {
                result.skip(.unknownKey)
                continue
            }
            let key = rows[rowIndex][column]
            switch output(of: cell) {
            case .failure(let reason): result.skip(reason)
            case .success(let text):
                if let first, first != key {
                    result.chordRules.append(ChordRule(keys: [first, key], kind: .prefix, output: text))
                } else if first == nil {
                    result.chordRules.append(ChordRule(keys: [key], output: text))
                } else {
                    result.skip(.malformedRow)
                }
            }
        }
    }
}
