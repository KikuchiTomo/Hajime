/// 合議で選んだ第 1 候補の，かなで書いた所を漢字に替えただけの表記が，点数でわずかしか劣らないときに，その漢字側の表記を第 1 候補にする規則．
///
/// 漢字とかなの方針は「どちらも正しければ漢字側」だが，AI モデルは学習したウェブの文に引かれてかなで書く向きに寄り，
/// 点数の足し合わせでも，漢字の表記がわずかな差で 2 番目になることが多い(開発用の文で，第 1 候補が方針と違う誤りの約半数)．
/// そのため，2 つの表記の点数の差が margin 以内で，漢字側の表記が，第 1 候補のひらがなの所を漢字にしただけの別の書き方なら，漢字側を前に出す．
/// 替えるのは，方針で漢字にする語の語幹の一覧(KanjiStemWords)の語幹にあたる所だけ．ふつうかなで書く語・使い方で書き分ける語(KanaKeptWords)に重なる所と，カタカナを漢字にする所は替えない
/// (前後の文字から漢字で書く使い方と分かるもの(「他の」．KanjiStemWords.isKanjiUsage)は替える)
public enum NotationPromotion {
    /// 点数の高い順の番号(ranking)を，漢字側に寄せた並びにする
    /// - Parameters:
    ///   - totals: 候補ごとの足した点数(番号は texts と同じ)．nil は採点できなかった候補
    ///   - margin: 第 1 候補との点数の差のうち，漢字側を前に出す上限．0 以下なら替えない
    public static func promoted(_ ranking: [Int], totals: [Double?], texts: [String], margin: Double) -> [Int] {
        guard margin > 0, let first = ranking.first, let firstTotal = totals[first] else { return ranking }
        let firstText = Array(texts[first])
        for index in ranking.dropFirst() {
            guard let total = totals[index] else { continue }
            // 並びは点数の高い順なので，差が margin を超えたら，あとはすべて超える
            guard firstTotal - total <= margin else { break }
            if isOpening(of: firstText, into: Array(texts[index])) {
                var result = ranking
                result.insert(result.remove(at: result.firstIndex(of: index) ?? 0), at: 0)
                return result
            }
        }
        return ranking
    }

    /// kana の，ひらがなの所だけを漢字に替えたものが kanji か．替えた所のどれかが，かなのまま残す語に重なるときは違う
    static func isOpening(of kana: [Character], into kanji: [Character]) -> Bool {
        guard kana != kanji else { return false }
        let differences = differences(kana, kanji)
        guard !differences.isEmpty else { return false }
        for difference in differences {
            let before = kana[difference.old], after = kanji[difference.new]
            guard !before.isEmpty, !after.isEmpty, before.allSatisfy(isHiragana), after.contains(where: isKanji),
                  !after.contains(where: isKatakana) else { return false }
            let reading = String(before), written = String(after)
            let preceding = String(kana[..<difference.old.lowerBound]), following = String(kana[difference.old.upperBound...])
            guard KanjiStemWords.isKanjiUsage(reading: reading, written: written, preceding: preceding, following: following)
                || (!KanaKeptWords.overlaps(kana, range: difference.old) && KanjiStemWords.contains(reading: reading, written: written, following: following))
            else { return false }
        }
        return true
    }

    /// 2 つの文字の並びの，一致しない部分の組(最長共通部分列で合わせる)．old は a の中の，new は b の中の位置
    private static func differences(_ a: [Character], _ b: [Character]) -> [(old: Range<Int>, new: Range<Int>)] {
        let n = a.count, m = b.count
        // longest[i][j] = a[i...] と b[j...] の最長共通部分列の長さ
        var longest = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                longest[i][j] = a[i] == b[j] ? longest[i + 1][j + 1] + 1 : max(longest[i + 1][j], longest[i][j + 1])
            }
        }
        var result: [(old: Range<Int>, new: Range<Int>)] = []
        var i = 0, j = 0
        var start: (Int, Int)?
        func close() {
            if let open = start { result.append((open.0..<i, open.1..<j)); start = nil }
        }
        while i < n || j < m {
            if i < n, j < m, a[i] == b[j] {
                close()
                i += 1
                j += 1
                continue
            }
            if start == nil { start = (i, j) }
            if j == m || (i < n && longest[i + 1][j] >= longest[i][j + 1]) { i += 1 } else { j += 1 }
        }
        close()
        return result
    }

    private static func isHiragana(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { (0x3041...0x3096).contains($0.value) || $0.value == 0x30FC }
    }

    private static func isKatakana(_ character: Character) -> Bool {
        character.unicodeScalars.contains { (0x30A1...0x30FA).contains($0.value) }
    }

    private static func isKanji(_ character: Character) -> Bool {
        character.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) || $0.value == 0x3005 }
    }
}
