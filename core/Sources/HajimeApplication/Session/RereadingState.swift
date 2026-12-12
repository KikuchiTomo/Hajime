import Foundation
import HajimeDomain

/// 打鍵が止まったあとの読み直しの状態．変換が分かれた文節(割れ)・注目している割れ・利用者が入れ替えた表記を持つ．
///
/// 割れは，読み直した読みのまま表示しているあいだだけ有効．入れ替えた表記は読みの範囲と一緒に覚え，打ち足したあとも当て続ける
struct RereadingState: Equatable {
    /// 変換が分かれた文節 1 つ．texts の 0 番目が見えていた表記，1 番目からが別の表記
    struct Tag: Equatable {
        var clause: ClauseDisagreement.Clause
        var texts: [String]
        var choice = 0

        var text: String { texts[choice] }
        /// 今の表記のほかの表記の位置．チップに並べる順(別の表記が先，元の表記が後)
        var entries: [Int] { Array(texts.indices.dropFirst()) + (choice == 0 ? [] : [0]) }
        /// 違う所だけを示すために落とす，どの表記にも共通の先頭と末尾のかなの数．漢字の途中では切らない(機械 と 機会 は 械 と 会 にしない)．
        /// 残りが 1 字だけか，かなだけになるときは末尾を落とさない(聞いて と 効いて は 聞 と 効 に，おいしく と 美味しく は おい と 美味 にしない)
        var commonEnds: (prefix: Int, suffix: Int) {
            let all = texts.map(Array.init)
            guard let first = all.first, let shortest = all.map(\.count).min() else { return (0, 0) }
            var prefix = 0
            while prefix < shortest, NotationEquivalence.isKana(first[prefix]), all.allSatisfy({ $0[prefix] == first[prefix] }) { prefix += 1 }
            var suffix = 0
            while suffix < shortest - prefix, NotationEquivalence.isKana(first[first.count - 1 - suffix]),
                  all.allSatisfy({ $0[$0.count - 1 - suffix] == first[first.count - 1 - suffix] }) { suffix += 1 }
            let remaining = all.map { $0.count - prefix - suffix }
            if remaining.contains(0) { return (0, 0) }
            let isPartial = remaining.contains(1) || all.contains { $0[prefix..<($0.count - suffix)].allSatisfy(NotationEquivalence.isKana) }
            return isPartial ? (prefix, 0) : (prefix, suffix)
        }

        /// 表記のうち，ほかの表記と違う所
        func differingText(_ index: Int) -> String {
            let ends = commonEnds
            return String(texts[index].dropFirst(ends.prefix).dropLast(ends.suffix))
        }
    }

    /// 利用者が入れ替えた表記
    struct Replacement: Equatable {
        var start: Int
        var reading: String
        var original: String
        var text: String
        /// 文の中の何個目の original か(0 から)．語の区切りを持たない文では，これで当てる所を決める
        var occurrence = 0

        var range: Range<Int> { start..<(start + reading.count) }

        /// 文に当てた候補．当てられなければ nil
        func applied(to candidate: Candidate, reading whole: String) -> Candidate? {
            guard whole.count >= range.upperBound, whole.dropFirst(start).prefix(reading.count) == reading else { return nil }
            if let replaced = CandidateSpan.replacing(candidate, in: range, with: text, reading: whole) { return replaced }
            // Zenzai が書き換えた文は語の区切りを持たないことがある．元の表記の位置で当てる
            guard let found = RereadingState.ranges(of: original, in: candidate.text).dropFirst(occurrence).first else { return nil }
            var result = candidate
            result.text = candidate.text.replacingCharacters(in: found, with: text)
            result.words = []
            result.trailingWord = nil
            return result
        }
    }

    /// text の中の part の位置(重ならないように前から)
    static func ranges(of part: String, in text: String) -> [Range<String.Index>] {
        var result: [Range<String.Index>] = []
        guard !part.isEmpty else { return result }
        var start = text.startIndex
        while let found = text.range(of: part, range: start..<text.endIndex) {
            result.append(found)
            start = found.upperBound
        }
        return result
    }

    /// 読み直しの途中．手順は 1 歩ずつ進める(InputSession.advanceRereading)
    enum Stage: Equatable {
        /// ほかの変換器の結果を待っている
        case waiting
        /// 割れた文節を 1 つずつ採点している．next は次に採点する割れ，scored は採点した数
        case scoring(clauses: [ClauseDisagreement.Clause], marks: [ClauseDisagreement.Mark], next: Int, scored: Int)
    }

    /// 同じ割れを見せたかを覚えるための鍵
    private struct Shown: Hashable {
        var reading: String
        var texts: [String]
    }

    /// 進めている読みと段
    private(set) var running: (reading: String, stage: Stage)?
    /// 読み直し終えた(やめたときも)読み
    private(set) var finishedReading: String?
    private(set) var clauses: [ClauseDisagreement.Clause] = []
    private(set) var tags: [Tag] = []
    private(set) var focus = 0
    private(set) var replacements: [Replacement] = []
    /// 割れがあってもチップを出さない(Esc で消した・時間がたって閉じた・前に見せた割れだけ)
    private(set) var hidesChip = false
    /// 利用者がキーで割れへ移って，チップを出したか．予測や入力中の候補より先に出す
    private(set) var isPinned = false
    /// この入力では，もう自動で示さない(Esc で消した)
    private var isDismissed = false
    private var shown: Set<Shown> = []

    static func == (a: RereadingState, b: RereadingState) -> Bool {
        a.finishedReading == b.finishedReading && a.clauses == b.clauses && a.tags == b.tags && a.focus == b.focus
            && a.replacements == b.replacements && a.hidesChip == b.hidesChip && a.isDismissed == b.isDismissed && a.shown == b.shown
            && a.running?.reading == b.running?.reading && a.running?.stage == b.running?.stage
    }

    var focused: Tag? { tags.indices.contains(focus) ? tags[focus] : nil }

    // MARK: - 進める

    func isFinished(_ reading: String) -> Bool { isDismissed || finishedReading == reading }

    mutating func run(_ reading: String, stage: Stage) { running = (reading, stage) }

    /// 示すものが無いか，間に合わなかったので，この読みの読み直しを終える
    mutating func finishWithoutTags(_ reading: String) {
        running = nil
        finishedReading = reading
        clauses = []
        tags = []
    }

    /// 読み直しを終え，割れを覚える．前に入れ替えた文節は，入れ替えた表記を選んだ形の割れにする．見せたことのある割れだけなら，チップは出さない
    mutating func finish(_ reading: String, clauses: [ClauseDisagreement.Clause], marks: [ClauseDisagreement.Mark]) {
        running = nil
        finishedReading = reading
        self.clauses = clauses
        var found = marks.map { Tag(clause: $0.clause, texts: [$0.clause.text] + $0.alternatives.map(\.text)) }
        // 打ち足すと文節の切り方が変わることがあるので，前に入れ替えた所を含む今の文節に移す
        let characters = Array(reading)
        var moved: [Replacement] = []
        for replacement in replacements {
            guard let clause = clauses.first(where: { $0.start <= replacement.start && replacement.range.upperBound <= $0.start + $0.count }) else { continue }
            let isWhole = clause.start == replacement.start && clause.count == replacement.reading.count
            let index = found.firstIndex { $0.clause.start == clause.start } ?? found.endIndex
            if index == found.endIndex { found.append(Tag(clause: clause, texts: [clause.text])) }
            // 1 つの文節に入れ替えが 2 つ入ったときは，両方を当てた表記にする
            let text = isWhole ? replacement.text : found[index].text.replacingOccurrences(of: replacement.original, with: replacement.text)
            guard text != clause.text else {
                if found[index].texts.count == 1 { found.remove(at: index) }
                continue
            }
            if !found[index].texts.contains(text) { found[index].texts.append(text) }
            found[index].choice = found[index].texts.firstIndex(of: text) ?? 0
            moved.removeAll { $0.start == clause.start }
            moved.append(makeReplacement(clause, characters: characters, text: text))
        }
        replacements = moved
        tags = found.sorted { $0.clause.start < $1.clause.start }
        let keys = tags.map { tag in
            Shown(reading: String(characters[tag.clause.start..<(tag.clause.start + tag.clause.count)]), texts: tag.texts)
        }
        // 選び終えた所と，前に見せた所のチップは，自動では出さない
        let fresh = tags.indices.filter { tags[$0].choice == 0 && !shown.contains(keys[$0]) }
        focus = fresh.first ?? 0
        hidesChip = fresh.isEmpty
        isPinned = false
        shown.formUnion(keys)
    }

    // MARK: - 操作

    /// 注目している割れを別の表記に替える．押すたびに 元の表記，別の表記 1，別の表記 2 の順に回る
    mutating func cycle() {
        guard let tag = focused else { return }
        choose((tag.choice + 1) % tag.texts.count)
    }

    /// 注目している割れを texts の index 番目の表記に替える
    mutating func choose(_ index: Int) {
        guard let tag = focused, tag.texts.indices.contains(index), let reading = finishedReading else { return }
        tags[focus].choice = index
        replacements.removeAll { $0.range.overlaps(tag.clause.start..<(tag.clause.start + tag.clause.count)) }
        if index != 0 {
            replacements.append(makeReplacement(tag.clause, characters: Array(reading), text: tag.texts[index]))
        }
    }

    private func makeReplacement(_ clause: ClauseDisagreement.Clause, characters: [Character], text: String) -> Replacement {
        let before = clauses.prefix { $0.start < clause.start }.map(\.text).joined()
        return Replacement(start: clause.start, reading: String(characters[clause.start..<(clause.start + clause.count)]), original: clause.text, text: text,
                           occurrence: Self.ranges(of: clause.text, in: before).count)
    }

    /// 前後の割れへ移る(端で止まる)．チップを出していなければ(isShowing が false)，文の頭か末尾に近い割れのチップを出す．割れが無ければ false
    mutating func move(forward: Bool, isShowing: Bool, reading: String) -> Bool {
        guard !tags.isEmpty, finishedReading == reading else { return false }
        if isShowing {
            focus = min(max(focus + (forward ? 1 : -1), 0), tags.count - 1)
        } else {
            focus = forward ? 0 : tags.count - 1
        }
        hidesChip = false
        isPinned = true
        return true
    }

    /// 割れと入れ替えをすべて片付け，この入力ではもう示さない．片付けるものがあれば true
    mutating func dismiss(reading: String) -> Bool {
        guard !tags.isEmpty && finishedReading == reading || !replacements.isEmpty else { return false }
        isDismissed = true
        running = nil
        tags = []
        clauses = []
        replacements = []
        return true
    }

    /// チップを閉じる(割れの下線は残す)
    mutating func hideChip() {
        hidesChip = true
        isPinned = false
    }

    // MARK: - 表示

    /// 入れ替えた表記を当てた文．読みや語の区切りが変わって当てられない入れ替えは飛ばす
    func applied(to candidate: Candidate, reading: String) -> Candidate {
        replacements.reduce(candidate) { current, replacement in replacement.applied(to: current, reading: reading) ?? current }
    }

    /// 打鍵が止まったときの文に当てられなくなった入れ替えを捨てる
    mutating func prune(for candidate: Candidate, reading: String) {
        replacements.removeAll { $0.applied(to: candidate, reading: reading) == nil }
    }

    /// 見えている文(shown)を，そろった所と割れに分けた区間．割れが無いか，割れを求めたときの文と違えば nil．
    /// focuses なら注目している割れを強調し，その割れの頭の位置(UTF-16 の数)も返す
    func segments(reading: String, shown: String, focuses: Bool) -> (segments: [MarkedText.Segment], anchor: Int?)? {
        guard !tags.isEmpty, finishedReading == reading else { return nil }
        var segments: [MarkedText.Segment] = []
        var agreed = ""
        var anchor: Int?
        var text = ""
        for clause in clauses {
            guard let index = tags.firstIndex(where: { $0.clause.start == clause.start }) else {
                agreed += clause.text
                text += clause.text
                continue
            }
            let tag = tags[index]
            let prefix = String(tag.text.prefix(tag.commonEnds.prefix)), suffix = String(tag.text.suffix(tag.commonEnds.suffix))
            segments.append(.init(agreed + prefix, style: .converted))
            text += prefix
            if focuses, index == focus { anchor = text.utf16.count }
            segments.append(.init(tag.differingText(tag.choice), style: focuses && index == focus ? .focused : .correction))
            text += tag.differingText(tag.choice) + suffix
            agreed = suffix
        }
        segments.append(.init(agreed, style: .converted))
        return text == shown ? (segments.filter { !$0.text.isEmpty }, anchor) : nil
    }
}

// 割れと入れ替えの字は入力内容そのものなので，ログには数だけを出す
extension RereadingState: CustomStringConvertible, CustomDebugStringConvertible {
    var description: String { "RereadingState(tags: \(tags.count), replacements: \(replacements.count))" }
    var debugDescription: String { description }
}

extension RereadingState.Tag: CustomStringConvertible, CustomDebugStringConvertible {
    var description: String { "Tag(texts: \(texts.count), choice: \(choice))" }
    var debugDescription: String { description }
}

extension RereadingState.Replacement: CustomStringConvertible, CustomDebugStringConvertible {
    var description: String { "Replacement(start: \(start), length: \(reading.count))" }
    var debugDescription: String { description }
}
