import Foundation
import HajimeApplication
import HajimeConverter
import HajimeDomain

/// 自作のエンジンの入力中の予測．第 1 候補の後ろの数語を読みの始まりにして，その続きを辞書の索引(ReadingIndex)と学習した語から引く．
/// 第 1 候補の前の部分(始まりより前の語)はそのまま使い，引いた語をつなぐ(今のエンジンの索引の予測と同じ値の求め方)
extension HajimeConverterSession {
    struct PredictionEntry {
        var candidate: ConvertedCandidate
        var isLearned: Bool
    }

    /// 予測の候補(値の高い順)
    func predictionEntries(for reading: String, best: ConvertedCandidate?, tuning: PredictionTuning, learned: [LearningMemory.Entry],
                           index: ReadingIndex?, typoCheck: PhraseTypoCheck) -> [PredictionEntry] {
        guard let best, !best.words.isEmpty else { return [] }
        let katakana = KanaWidth.katakana(from: reading)
        // 第 1 候補の語の読みが，打った読みと一致しないとき(読みのままの文字を含むとき)は，位置が合わないので使わない
        guard best.words.map(\.ruby).joined() == katakana else { return [] }
        var starts: [Int] = []
        var consumed = 0
        for word in best.words {
            starts.append(consumed)
            consumed += word.ruby.count
        }
        let characters = Array(katakana)
        var results: [PredictionEntry] = []
        for word in stride(from: best.words.count - 1, through: max(0, best.words.count - tuning.lookbackWords), by: -1) {
            let prefixCount = characters.count - starts[word]
            let head = Array(best.words[..<word])
            // 第 1 候補の値から，始まり以降の語の値を引いたものを，前の部分の値とする
            let headValue = Double(best.value) - best.words[word...].reduce(0) { $0 + Double($1.value) }
            let headText = head.map(\.surface).joined()
            let prefix = String(characters[starts[word]...])
            // 学習した語の続き(確定した語句の予測)．1 回だけ学んだ打ち間違いらしい語句は出さない
            for entry in learned where entry.ruby.count > prefixCount && entry.ruby.hasPrefix(prefix) {
                if entry.count == 1, typoCheck.looksMistyped(phrase: entry.surface, reading: KanaWidth.hiragana(from: entry.ruby)) { continue }
                let value = LearningMemory.value(count: entry.count, rubyCount: entry.ruby.count, maximumCount: DefaultSettings.converterLearningMaximumCount)
                var added = ConvertedWord(surface: entry.surface, ruby: entry.ruby, leftClass: entry.leftClass, rightClass: entry.rightClass,
                                          meaning: entry.meaning, value: value)
                added.isLearned = true
                let candidate = ConvertedCandidate(text: headText + entry.surface, value: Float(headValue) + value, readingCount: reading.count,
                                                   words: head + [added], kind: .word)
                guard candidate.text != best.text else { continue }
                results.append(PredictionEntry(candidate: candidate, isLearned: head.allSatisfy(\.isLearned)))
            }
            guard tuning.usesIndex, let index, prefixCount >= tuning.minimumPrefix else { continue }
            for match in index.matches(prefix: prefix, limit: tuning.count, lengthPenalty: tuning.lengthPenalty, minimumScore: tuning.minimumScore) {
                let rest = match.reading.count - prefixCount
                let wordScore = match.value - tuning.lengthPenalty * Double(rest)
                let added = ConvertedWord(surface: match.word, ruby: match.reading, leftClass: match.leftID, rightClass: match.rightID,
                                          meaning: match.middleID, value: Float(match.value))
                let candidate = ConvertedCandidate(text: headText + match.word, value: Float(headValue + wordScore), readingCount: reading.count,
                                                   words: head + [added], kind: .word)
                guard candidate.text != best.text else { continue }
                results.append(PredictionEntry(candidate: candidate, isLearned: false))
            }
        }
        var seen = Set<String>()
        // 同じ表記は値の高い方を残す
        return results.sorted { $0.candidate.value > $1.candidate.value }.filter { seen.insert($0.candidate.text).inserted }
    }
}
