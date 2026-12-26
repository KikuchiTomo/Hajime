// azooKey の fork を組み込むときだけ(Package.swift の trait AzooKey)
#if AzooKey
import HajimeDomain
import KanaKanjiConverterModule

/// 打っている途中の文の，読みの変わっていない前の部分を，前に見せた AI の変換の文にそろえる．
///
/// AI の変換が 1 キーの時間に収まらない環境では，キーごとに速い変換(AI を使わない)を先に見せ，AI の変換が届いたら出し直す．
/// 速い変換は文の全体を作り直すので，前の部分も，キーのたびに速い変換の書き方(ついて)と AI の書き方(着いて)を往復してちらつく．
/// 前の部分は AI の書き方のまま残し，打ち足した末尾だけを速い変換の文にする
struct ShownContinuity {
    typealias Candidate = KanaKanjiConverterModule.Candidate

    /// 前に求めた AI の変換の文(文全体の第 1 候補)と，その読み
    var reading: String
    var candidate: Candidate
    /// 見せたあとで別の書き方に変えた所(読みの範囲と，前の書き方)．末尾から遠い所では，打鍵が止まるまで前の書き方に戻さない
    var abandoned: Set<Writing> = []
    /// 末尾から遠くなったあとで書き方を変えた所(読みの範囲)．打鍵が止まるまで，もう変えない
    var rewritten: [Range<Int>] = []

    struct Writing: Hashable {
        var range: Range<Int>
        var text: String
    }

    /// candidate(reading を速く変換した文)の先頭を，AI の変換の文に替えたもの．替える所が無ければ nil．
    /// 読みが同じ範囲で，両方の文の語が切れるいちばん後ろの位置まで替える(語の途中でつなぐと，どちらの文にも無い語ができる)
    /// - Parameter typed: 読みの先頭から決まった文字数までを，前に速く変換した文．速い変換どうしではそこまでの書き方が変わっていないなら，
    ///   後ろの語とつながって切れ目が無くなっていても(暖かい → 暖かいそば の 1 語)，AI の文(温かい)に続きの分だけを付ける
    func continued(_ candidate: Candidate, reading: String, typed: (Int) -> String? = { _ in nil }) -> Candidate? {
        guard let before = Self.ends(of: self.candidate, reading: self.reading), let now = Self.ends(of: candidate, reading: reading) else { return nil }
        let unchanged = Self.commonLength(self.reading, reading)
        let shared = Set(before).intersection(now).filter { $0 <= unchanged }.max() ?? 0
        var result = candidate
        var joined: (index: Int, rest: [DicdataElement])?
        for (index, end) in before.enumerated().reversed() where joined == nil && end > shared && end <= unchanged {
            // 短い語は，続きを打つと別の語になる(さん → さんぽ)．かなのまま見せている長さ(LiveConversionRule)より長い語か，
            // AI の文が続きの字まで見て切った所(後｜であ)だけを分ける
            let minimum = end < self.reading.count ? 1 : DefaultSettings.liveConversionHeldWordLength + 1
            joined = typed(end).flatMap { Self.extensionOf($0, to: candidate, ends: now, from: end, minimum: minimum) }.map { (index, $0) }
        }
        if let joined {
            result.data = Array(self.candidate.data[...joined.index]) + joined.rest
            // 語を途中で分けたので，この文の語は学習に使わない
            result.isLearningTarget = false
        } else {
            guard let kept = before.lastIndex(of: shared), let replaced = now.lastIndex(of: shared) else { return nil }
            result.data = Array(self.candidate.data[...kept] + candidate.data[(replaced + 1)...])
        }
        result.text = result.data.map(\.word).joined()
        return result.text == candidate.text ? nil : result
    }

    /// 新しく届いた AI の変換の文(candidate)で，打っている途中に見せる文．末尾から遠い所の書き方は，続けて 2 回同じ書き方になるまで(latest と
    /// 同じになるまで)変えず，一度変えた所はもう変えない．AI の変換は，後ろに 1 字足しただけで遠く前の書き方を変え，次の字でまた
    /// 戻すことがある(後で → あとで → 後で)．打鍵が止まったら AI の変換の文をそのまま見せるので，最後の文は変わらない
    /// - Parameter latest: 1 つ前に届いた AI の変換の文(前の書き方を残す前の文)
    func received(_ candidate: Candidate, reading: String, latest: ShownContinuity?) -> ShownContinuity {
        var result = ShownContinuity(reading: reading, candidate: candidate, abandoned: abandoned, rewritten: rewritten)
        guard let before = Self.ends(of: self.candidate, reading: self.reading), let now = Self.ends(of: candidate, reading: reading) else { return result }
        let unchanged = Self.commonLength(self.reading, reading)
        let near = reading.count - DefaultSettings.liveRewriteConfirmationDistance
        var data: [DicdataElement] = []
        var (start, old, new) = (0, 0, 0)
        for end in Set(before).intersection(now).sorted() where end <= unchanged {
            guard let oldEnd = before.lastIndex(of: end), let newEnd = now.lastIndex(of: end) else { continue }
            let shown = self.candidate.data[old...oldEnd], next = candidate.data[new...newEnd]
            let shownText = shown.map(\.word).joined(), nextText = next.map(\.word).joined()
            let writing = Writing(range: start..<end, text: nextText)
            let isNear = end > near
            let isRewritten = shownText == nextText || isNear
                || (latest?.text(in: writing.range, of: reading) == nextText && !abandoned.contains(writing) && !rewritten.contains { $0.overlaps(writing.range) })
            if isRewritten, shownText != nextText {
                result.abandoned.insert(Writing(range: writing.range, text: shownText))
                if !isNear { result.rewritten.append(writing.range) }
            }
            data += isRewritten ? next : shown
            (start, old, new) = (end, oldEnd + 1, newEnd + 1)
        }
        result.candidate.data = data + candidate.data[new...]
        result.candidate.text = result.candidate.data.map(\.word).joined()
        return result
    }

    /// 読みの range に当たる字．端が語の切れ目でないか，そこまでの読みが違えば nil
    private func text(in range: Range<Int>, of reading: String) -> String? {
        guard let ends = Self.ends(of: candidate, reading: self.reading), Self.commonLength(self.reading, reading) >= range.upperBound,
              let last = ends.lastIndex(of: range.upperBound) else { return nil }
        guard range.lowerBound > 0 else { return candidate.data[...last].map(\.word).joined() }
        guard let first = ends.lastIndex(of: range.lowerBound), first < last else { return nil }
        return candidate.data[(first + 1)...last].map(\.word).joined()
    }

    /// candidate の字が typed で始まるとき，読みの position から後ろの語．position が語の途中なら，その語の残りの字を 1 語にする．
    /// 途中で分ける語の，position までの読みが minimum 字より短ければ nil
    private static func extensionOf(_ typed: String, to candidate: Candidate, ends: [Int], from position: Int, minimum: Int) -> [DicdataElement]? {
        guard candidate.text.hasPrefix(typed), let index = ends.firstIndex(where: { $0 > position }) else { return nil }
        let word = candidate.data[index]
        let start = ends[index] - word.ruby.count
        guard position - start >= minimum else { return nil }
        let head = typed.count - candidate.data[..<index].reduce(0) { $0 + $1.word.count }
        guard head > 0, head < word.word.count else { return nil }
        var rest = word
        rest.word = String(word.word.dropFirst(head))
        rest.ruby = String(word.ruby.dropFirst(position - start))
        return [rest] + candidate.data[(index + 1)...]
    }

    private static func commonLength(_ first: String, _ second: String) -> Int {
        zip(first, second).prefix { $0 == $1 }.count
    }

    /// 語ごとの，語の終わりの読みの位置．語をつないでも文や読みにならなければ(記号や日付の候補) nil
    private static func ends(of candidate: Candidate, reading: String) -> [Int]? {
        guard !candidate.data.isEmpty, candidate.data.lazy.map(\.word).joined() == candidate.text else { return nil }
        var end = 0
        let ends = candidate.data.map { element -> Int in
            end += element.ruby.count
            return end
        }
        return end == reading.count ? ends : nil
    }
}
#endif
