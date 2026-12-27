import Foundation
import HajimeConverter
import HajimeDomain
import HajimeEngine

/// 自作のエンジンの辞書の接続のコストを，読みと表記の組から学び直す(平均化した構造化パーセプトロン)．
///
/// 組ごとに，格子の最短の経路(探索のデータを使わない)と，表記を読みにそろえた経路(正解)を求め，表記か区切りが違えば
/// 正解の経路の接続のコストを rate だけ下げ，最短の経路の接続を rate だけ上げる(表記と区切りが同じで品詞だけ違うときは変えない)．
/// zenz の組は文の途中から始まることが多いので，文の頭からの接続は --begin を付けたときだけ変える．
/// 最後に，更新の平均を元の表に足した辞書を書く．開発用と評価用の文(--exclude で渡す TSV の 2 列目以降)と同じ文を含む組は使わない
enum ConnectionTraining {
    struct Sample {
        var reading: String
        var text: String
    }

    static func run(samplesPath: String, dictionaryPath: String, outputPath: String) throws {
        let arguments = Arguments()
        let limit = arguments.value(of: "--limit").flatMap(Int.init) ?? 200_000
        let rate = arguments.value(of: "--rate").flatMap(Float.init) ?? 0.1
        let epochs = arguments.value(of: "--epochs").flatMap(Int.init) ?? 1
        let learnsBegin = CommandLine.arguments.contains("--begin")
        let excluded = try excludedSentences(paths: arguments.values(of: "--exclude"))
        let samples = try loadSamples(path: samplesPath, limit: limit, excluded: excluded)
        print("学ぶ組: \(samples.count)(除いた文の種類: \(excluded.count))，回数: \(epochs)，幅: \(rate)，文の頭: \(learnsBegin ? "変える" : "変えない")")

        // 辞書をメモリーに読み，接続の表をその場で書き換えながら変換する(辞書の Data はこの領域を写さずに指す)
        let file = try Data(contentsOf: URL(fileURLWithPath: dictionaryPath))
        guard !file.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: file.count, alignment: 16)
        defer { buffer.deallocate() }
        file.withUnsafeBytes { bytes in
            // 空でないことは上で確かめた
            if let source = bytes.baseAddress { buffer.copyMemory(from: source, byteCount: file.count) }
        }
        let dictionary = try ConverterDictionary(data: Data(bytesNoCopy: buffer, count: file.count, deallocator: .none))
        let classes = try dictionary.partOfSpeechText.map { text throws(PartOfSpeechTable.ParseError) in try PartOfSpeechTable(text: text) } ?? .azooKey
        let converter = LatticeConverter(dictionary: dictionary, settings: ConverterEvaluation.latticeSettings(classes: classes))
        let count = dictionary.classCount
        let table = (buffer + dictionary.connectionTableOffset).bindMemory(to: Float.self, capacity: count * count)
        let base = Array(UnsafeBufferPointer(start: table, count: count * count))
        // 平均化: 重みの更新を step 回目に行ったら，その更新に step を掛けて accumulated に足す．平均 = 今の重み − accumulated / 全体の歩数
        var accumulated = [Double](repeating: 0, count: count * count)
        var step = 1
        let begin = classes.begin

        func transitions(_ path: LatticeConverter.Path) -> [Int] {
            var result: [Int] = []
            var previous = begin
            for (index, word) in path.words.enumerated() {
                if index > 0 || learnsBegin { result.append(previous * count + word.leftClass) }
                previous = word.rightClass
            }
            return result
        }

        for epoch in 1...epochs {
            var wrong = 0
            var aligned = 0
            for (index, sample) in samples.enumerated() {
                defer { step += 1 }
                guard let gold = converter.alignedPath(text: sample.text, reading: sample.reading) else { continue }
                aligned += 1
                guard let predicted = converter.bestPath(for: sample.reading) else { continue }
                let same = predicted.words.count == gold.words.count
                    && zip(predicted.words, gold.words).allSatisfy { $0.surface == $1.surface && $0.range == $1.range }
                if same { continue }
                wrong += 1
                var change: [Int: Float] = [:]
                for t in transitions(gold) { change[t, default: 0] -= rate }
                for t in transitions(predicted) { change[t, default: 0] += rate }
                for (t, delta) in change where delta != 0 {
                    table[t] += delta
                    accumulated[t] += Double(step) * Double(delta)
                }
                if (index + 1) % 20_000 == 0 {
                    print("  \(epoch) 回目 \(index + 1) 組: そろえた \(aligned)，違った \(wrong)(\(String(format: "%.1f", Double(wrong) * 100 / Double(max(aligned, 1))))%)")
                }
            }
            print("\(epoch) 回目: そろえた \(aligned)，違った \(wrong)(\(String(format: "%.1f", Double(wrong) * 100 / Double(max(aligned, 1))))%)")
        }

        // 平均の重みを書く
        var averaged = [Float](repeating: 0, count: count * count)
        var changed = 0
        var largest: Float = 0
        for t in 0..<(count * count) {
            averaged[t] = table[t] - Float(accumulated[t] / Double(step))
            let delta = averaged[t] - base[t]
            if delta != 0 { changed += 1 }
            largest = max(largest, abs(delta))
        }
        averaged.withUnsafeBytes { bytes in
            if let source = bytes.baseAddress { (buffer + dictionary.connectionTableOffset).copyMemory(from: source, byteCount: bytes.count) }
        }
        try Data(bytes: buffer, count: file.count).write(to: URL(fileURLWithPath: outputPath), options: .atomic)
        print("書きました: \(outputPath)(変えた接続 \(changed)，最大の変化 \(String(format: "%.2f", largest)))")
    }

    /// 除く文: TSV の 2 列目以降(| で区切った正解も)を，文の終わりの字で区切ったもの
    static func excludedSentences(paths: [String]) throws -> Set<String> {
        var result = Set<String>()
        for path in paths {
            for line in try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n") {
                for column in line.split(separator: "\t").dropFirst() {
                    for answer in column.split(separator: "|") {
                        for sentence in sentences(of: String(answer)) where sentence.count >= 4 { result.insert(sentence) }
                    }
                }
            }
        }
        return result
    }

    static func sentences(of text: String) -> [String] {
        text.split(whereSeparator: { "。！？!?\n".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// zenz の形の JSON Lines("input" がカタカナの読み，"output" が表記)か，TSV(1 列目が読み，2 列目が表記．拡張子 .tsv)．
    /// 読みがかなと長音と句読点だけの組だけを使う
    static func loadSamples(path: String, limit: Int, excluded: Set<String>) throws -> [Sample] {
        let allowed = CharacterSet(charactersIn: Unicode.Scalar(0x3041)!...Unicode.Scalar(0x3096)!)
            .union(CharacterSet(charactersIn: Unicode.Scalar(0x30A1)!...Unicode.Scalar(0x30F6)!)).union(CharacterSet(charactersIn: "ー、。！？「」"))
        if path.hasSuffix(".tsv") {
            var samples: [Sample] = []
            for line in try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n") where samples.count < limit {
                let columns = line.split(separator: "\t", omittingEmptySubsequences: false)
                guard columns.count >= 2, !columns[0].isEmpty, !columns[1].isEmpty, columns[0].unicodeScalars.allSatisfy(allowed.contains) else { continue }
                let text = String(columns[1])
                if sentences(of: text).contains(where: excluded.contains) { continue }
                samples.append(Sample(reading: String(columns[0]), text: text))
            }
            return samples
        }
        guard let handle = FileHandle(forReadingAtPath: path) else { throw CocoaError(.fileNoSuchFile) }
        defer { try? handle.close() }
        var samples: [Sample] = []
        var pending = Data()
        while samples.count < limit {
            let chunk = handle.readData(ofLength: 1 << 22)
            if chunk.isEmpty { break }
            pending.append(chunk)
            while samples.count < limit, let newline = pending.firstIndex(of: 0x0a) {
                let line = pending[pending.startIndex..<newline]
                pending = pending[(newline + 1)...]
                guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                      let input = object["input"] as? String, let output = object["output"] as? String,
                      !input.isEmpty, !output.isEmpty, input.unicodeScalars.allSatisfy(allowed.contains) else { continue }
                if sentences(of: output).contains(where: excluded.contains) { continue }
                samples.append(Sample(reading: input, text: output))
            }
            pending = Data(pending)
        }
        return samples
    }
}
