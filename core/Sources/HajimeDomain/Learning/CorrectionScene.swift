/// 変換した文の中の，ある語の場面(前後にあるもの)．直した変換の記録が同じ場面のものかを見分ける(文脈学習．R-33)
public struct CorrectionScene: Sendable, Equatable {
    /// 前にあるもの．入力の中だけで見たものと，入力の前の文字まで見たもの(違うときだけ)
    let previous: [CorrectionNeighbor]
    let next: CorrectionNeighbor
    /// 入力の前に文字があるか
    let hasLeadingText: Bool
    /// 1 語だけの入力で，前の文も無いか
    var isAlone: Bool { !hasLeadingText && previous == [.edge] && next == .edge }

    /// - Parameters:
    ///   - range: 語の，読みの中の範囲
    ///   - leading: 入力の前にある文字．比べるのに使うだけで，記録には残さない．無ければ空
    ///   - okurigana: 語に含めた送りがな(CorrectionRecord.okurigana)．後ろの手がかりは，送りがなから数える
    public init(in sentence: AlignedConversion, range: Range<Int>, leading: String, okurigana: String = "") {
        let inside = sentence.text(before: range.lowerBound)
        let near = CorrectionNeighbor(before: inside)
        hasLeadingText = !leading.allSatisfy(\.isWhitespace)
        let far = hasLeadingText ? CorrectionNeighbor(before: leading + inside) : near
        previous = far == near ? [near] : [near, far]
        next = CorrectionNeighbor(after: okurigana + sentence.text(from: range.upperBound))
    }
}

extension CorrectionRecord {
    /// この直しをした場面と同じ場面か．前と後ろの語が同じか，片側の語だけが同じ(短い語は除く)か，弱い手がかりなら両側とも同じか，どちらも 1 語だけの入力
    ///
    /// 片側だけ同じ場面は，反対側の語が違うので，同じ読みの別の表記が正解のことがある(「彼女が」の前では「受賞」でも，あとが「した」なら「授賞」ではない)．
    /// 隣の語が短いと(「犬が」「彼の」)どの文にも現れるので，使うのは `DefaultSettings.correctionSingleSideMinimumLength` 字以上のときだけにする
    public func applies(in scene: CorrectionScene) -> Bool {
        let previousSame = scene.previous.contains(previous), nextSame = scene.next == next
        if previousSame, nextSame, [previous, next].contains(where: { if case .word = $0 { true } else { false } }) { return true }
        if case .word(let word) = previous, previousSame, word.count >= DefaultSettings.correctionSingleSideMinimumLength { return true }
        if case .word(let word) = next, nextSame, word.count >= DefaultSettings.correctionSingleSideMinimumLength { return true }
        guard scene.previous.contains(previous), scene.next == next else { return false }
        // 両側に手がかりがある(片方が入力の端でもよい)
        if !isAlone { return previous != .unclear && next != .unclear }
        return true
    }

    /// 場面が違っても使ってよい名前の直しか．戻されたことがあれば使わない
    func spreads(toName kind: NameKind?) -> Bool {
        guard let nameKind, let kind, revertedCount == 0, reading.count > 1 else { return false }
        return nameKind.matches(kind)
    }

    /// 敬称か役職の前で直した人名を，同じ表記が敬称か役職の前に出た所にも使ってよいか(「天さん」を「孝さん」に直したとき)．
    /// ほかの所で直しただけなら使わない(「皆は」を「美奈は」に直しても，「皆さん」は変えない)
    func spreadsBeforeSuffix(rejecting text: String) -> Bool {
        guard rejected == text, spreads(toName: .person) else { return false }
        switch next {
        case .word(let following), .weak(let following): return DefaultSettings.personSuffixes.contains(where: following.hasPrefix)
        case .edge, .unclear: return false
        }
    }

    /// 前の語が，あいだのかなまで同じか
    func follows(sameWordIn scene: CorrectionScene) -> Bool {
        if case .word = previous { scene.previous.contains(previous) } else { false }
    }

    /// 文の中に，同じ場面で選んだ表記があるか(この直しを使って出した表記とみる)
    /// - Parameter limit: 見る範囲．nil なら文の全体
    public func isUsed(in sentence: AlignedConversion, leading: String, within limit: Range<Int>? = nil) -> Bool {
        // 確定のたびに全部の行で呼ぶので，表記の頭の字が文に無い行は先に外す(送りがなを除いた形も，頭の字は同じ)
        guard sentence.mayContain(chosen) else { return false }
        // 送りがなまで含めた直しは，活用した形に使ったものも見る
        return [self, stem].compactMap { $0 }.contains { form in
            sentence.ranges(text: form.chosen, reading: form.reading).contains { range in
                guard limit?.overlaps(range) ?? true else { return false }
                return form.spreads(toName: sentence.nameKind(in: range)) || form.applies(in: CorrectionScene(in: sentence, range: range, leading: leading, okurigana: form.okurigana))
            }
        }
    }

    /// 同じ直しの行が，違う場面でそろい，別の場面で退けた表記のまま確定したことも，戻したことも無いか
    public static func agree(_ records: [CorrectionRecord]) -> Bool {
        guard records.allSatisfy({ $0.revertedCount == 0 && $0.keptCount == 0 }) else { return false }
        // 前後の語のどちらかが違えば違う場面とみる．手がかりの無い行はまとめて 1 つと数える
        return Set(records.map { [$0.previous, $0.next] }).count >= DefaultSettings.correctionScenesToSpread
    }
}

extension CorrectionScene: CustomStringConvertible, CustomDebugStringConvertible {
    // 前後の語は入力内容なので，ログには種類だけを出す
    public var description: String { "CorrectionScene(previous: \(previous), next: \(next))" }
    public var debugDescription: String { description }
}
