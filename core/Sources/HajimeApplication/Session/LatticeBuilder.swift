import HajimeDomain

/// 読みを文節に分け，文節ごとの候補を集めて文節格子を作る．
///
/// 区切りは，読み全体の第 1 候補(ライブ変換で見えている文)の語の並びから決める(ClauseSplitter)．
/// 格子の 1 段目がライブ変換の表示と同じになり，見比べる手間が出ないため．
/// 語の並びが分からないときは，その文と食い違わない文節の候補のうちいちばん短いもので切る
@MainActor
struct LatticeBuilder {
    let converter: any KanaKanjiConverting
    /// 上の枝(字種)を作るときに，読みに残った英字(英語と判定した語)をかなにするローマ字の表
    var romajiTable: RomajiTable = .standard
    /// 文節の候補を前後の語とのつながりで並べ替えるもの．nil なら文節の読みだけで求めた順のまま(設定の contextualSegmentCandidates)
    var contextRanker: SegmentContextRanker?
    /// 文節の候補の 2 番目から後ろを，文の中での点数(検証木．ADR 0016)で並べ替えるもの．nil なら並べ替えない(設定の candidateReranking)
    var scorer: (any CandidateScoring)?
    /// 絵文字の候補の置き場所．文節の候補を作ったり並べ替えたりしたあとに置き直す(並べ替えで見えない位置に押し下げられないように)．
    /// nil なら置き直さない(絵文字に変換しない設定)
    var emojiPlacement: EmojiPlacement?
    /// 文節の読みの全体が一致する辞書の語を，文節の候補の上のほうに集める規則．nil なら集めない
    var exactWords: ExactWordPlacement?
    /// 読み全体の中の範囲を，打ったキーをローマ字として読み直したかな．英単語にした語(「demo」「met」+「やく」)にかかる範囲だけ返す
    /// (Composition.romajiReading(ofReading:))．その文節に日本語の候補を足し，区切りを変えても日本語に戻せるようにする．nil なら足さない
    var romajiReading: ((Range<Int>) -> String?)?
    /// 複合名詞・接尾辞・助詞の並びの追加分の規則を使わない区切りで文節を分けるか．一覧に出す，文節を 1 か所だけ替えた文を作るときだけ true にする
    var usesBaselineClauses = false

    /// Space を押したときに見えていた，読み全体を変換した文．この読みの幹は，変換器の今の第 1 候補ではなくこの文から作る
    /// (InputSession.sentenceKeptInConversion)．nil なら変換器の第 1 候補
    var shownSentence: (candidate: Candidate, reading: String)?

    /// 幹にする，読み全体を変換した文
    private func sentence(for reading: String) -> Candidate? {
        if let shownSentence, shownSentence.reading == reading { return shownSentence.candidate }
        return converter.candidates(for: reading).first { $0.readingCount == reading.count }
    }

    /// 文節の前後にある文字(幹で見えている文字)．文節の候補を文の中で採点するのに使う
    struct SegmentContext: Equatable {
        var before: String
        var after: String
    }

    /// lattice の index の文節の前後にある，今見えている文字
    static func context(in lattice: SegmentLattice, at index: Int) -> SegmentContext {
        SegmentContext(before: lattice.segments.prefix(index).map(\.selected.text).joined(),
                       after: lattice.segments.dropFirst(index + 1).map(\.selected.text).joined())
    }

    func build(reading: String, focus: InitialFocus = .automatic) -> SegmentLattice {
        let sentence = sentence(for: reading)
        // 登録した読みを全部打ったときは，登録した語を途中で切らずに 1 つの文節にする
        var lattice = SegmentLattice(segments: converter.hasRegisteredWord(for: reading)
            ? [makeSegment(start: 0, length: reading.count, reading: reading, preferred: sentence?.text)]
            : clauseSegments(of: reading, sentence: sentence) ?? segments(of: reading, from: 0, sentence: sentence?.text))
        lattice.focusedIndex = lattice.initialFocus(focus)
        return lattice
    }

    /// Space ですぐ出す分岐図．build と同じ区切りと幹(ライブ変換で見えている文)を持ち，文節ごとの候補はまだ求めない(isPending)．
    /// 候補は filled で文節ごとにあとから求める．文節が 1 つにしかならない読みは，区切りを候補で決めるので build と同じに求める
    func quickBuild(reading: String, focus: InitialFocus = .automatic) -> SegmentLattice {
        let sentence = sentence(for: reading)
        guard !converter.hasRegisteredWord(for: reading), let plan = clausePlan(of: reading, sentence: sentence) else { return build(reading: reading, focus: focus) }
        var lattice = SegmentLattice(segments: plan.map { pendingSegment($0, reading: reading) })
        lattice.focusedIndex = lattice.initialFocus(focus)
        return lattice
    }

    /// 候補をまだ求めていない文節のうち，文節の読みが isReady を満たすものだけ候補を求める
    func filled(_ lattice: SegmentLattice, reading: String, where isReady: (String) -> Bool) -> SegmentLattice {
        var result = lattice
        for index in result.segments.indices where result.segments[index].isPending {
            let segment = result.segments[index]
            if isReady(String(reading.dropFirst(segment.readingStart).prefix(segment.readingLength))) {
                result.segments[index] = filled(segment, reading: reading)
            }
        }
        return result
    }

    /// 候補をまだ求めていない文節の候補を求める．選んでいる字種と，選び直したかは残す
    func filled(_ segment: SegmentLattice.Segment, reading: String) -> SegmentLattice.Segment {
        guard segment.isPending else { return segment }
        let preferred = segment.candidates.first.flatMap { $0.origin == .sentencePart ? $0.text : nil }
        var result = makeSegment(start: segment.readingStart, length: segment.readingLength, reading: reading, preferred: preferred)
        if case .variant(let index) = segment.choice, result.variants.indices.contains(index) { result.choice = segment.choice }
        result.isDecided = segment.isDecided
        return result
    }

    /// 上の枝(字種)と同じ表記の候補を除く(第 1 候補は残す)．前後の文脈での並べ替えをあとに回すときも，候補はすぐこの形で見せる
    static func withoutVariantDuplicates(_ segment: SegmentLattice.Segment) -> SegmentLattice.Segment {
        let variantTexts = Set(segment.variants.map(\.text))
        var result = segment
        result.candidates = segment.candidates.enumerated().filter { $0.offset == 0 || !variantTexts.contains($0.element.text) }.map(\.element)
        result.choice = choice(of: segment, in: result.candidates)
        return result
    }

    /// 点数での並べ替えを，その場で求めるか(now)，前もって求めた点数があるときだけにして無ければあとに回すか(later)
    enum ScoringTiming {
        case now
        case later
    }

    /// 文節の 2 番目から先の候補を，前後の語とのつながりで並べ替える(文節の読みだけの候補は前後を知らないため)．
    /// 並べ替えは前後の語を含めた変換を求めるので，文節を作るたびには行わず，候補を見せる文節だけに行う
    /// (打鍵が止まったあいだに分岐図を前もって作る 1 歩と，文節の長さの先読みを遅くしないため)．
    /// 枝を見せるか・自動で選ぶ文節かの計算(isConfident・confidenceGap)は変えない．選んでいる候補は並べ替えたあとも選んだまま．
    /// 採点するもの(scorer)があれば，そのあとで 2 番目から後ろを，前後の文節の幹の文字(context)を左右の文脈にした検証木の点数の順にする．
    /// scoring が later なら，前もって求めた点数が無いときは採点を待たずに返し，awaitsScoring を付ける(あとで scored で並べ替える)
    func rankedByContext(_ segment: SegmentLattice.Segment, reading: String, context: SegmentContext,
                         scoring: ScoringTiming = .now) -> SegmentLattice.Segment {
        guard contextRanker != nil || scorer != nil, !segment.isPending, !segment.isContextRanked else { return segment }
        var result = segment
        let variantTexts = Set(segment.variants.map(\.text))
        // 利用者が候補を動かしたあとなら，選んでいる候補とそれより前は動かさない(あとから並べ替えるとき)
        var fixed = 1
        if case .candidate(let selected) = segment.choice { fixed = max(1, selected + 1) }
        // 英単語にした語をローマ字として読んだ候補と，打ち間違いを直した読みの候補(どちらも 2 番目から並べたもの)は，
        // 文脈の候補で押し下げない(日本語に戻す候補・直した候補を見える所に残す)
        fixed = max(fixed, 1 + segment.candidates.dropFirst().prefix { $0.origin == .romajiReading || $0.origin == .correction }.count)
        // 決まった位置に出す候補(登録した語・コマンド)と，その前の候補も動かさない
        fixed = max(fixed, (segment.candidates.lastIndex(where: \.keepsPlace) ?? -1) + 1)
        // 読み直しで入れた別の表記と，再変換の別の読みの候補も，2 番目から動かさない
        fixed = max(fixed, 1 + segment.pinnedAlternatives)
        let ranked = contextRanker?.ranked(segment.candidates, start: segment.readingStart, length: segment.readingLength, reading: reading, fixed: fixed)
            ?? segment.candidates
        // 上の枝(字種)と同じ表記は除いてから採点する(あとから採点するときと同じ問いにし，打鍵の合間に求めた点数を使えるようにする)
        result.candidates = ranked.enumerated().filter { $0.offset == 0 || !variantTexts.contains($0.element.text) }.map(\.element)
        result.isContextRanked = true
        result.awaitsScoring = scorer != nil
        result = reranked(result, reading: reading, context: context, computes: scoring == .now)
        result.candidates = placingExactWords(result.candidates, segment: segment, reading: reading)
        result.candidates = placingEmoji(result.candidates, segment: result, reading: reading)
        result.choice = Self.choice(of: segment, in: result.candidates)
        return result
    }

    /// あとに回した並べ替えに使う点数を，待たずに裏で求めておく．求め終えていれば true(InputSession.continueScoring)
    func prepareScoring(_ segment: SegmentLattice.Segment, reading: String, context: SegmentContext) -> Bool {
        guard segment.awaitsScoring, let scorer else { return true }
        let texts = CandidateReranking.textsToScore(segment.candidates, adding: [], readingCount: segment.readingLength)
        guard !texts.isEmpty else { return true }
        return scorer.prepareScores(of: texts, reading: String(reading.dropFirst(segment.readingStart).prefix(segment.readingLength)),
                                    before: context.before, after: context.after)
    }

    /// あとに回した点数での並べ替え(awaitsScoring)をする(InputSession.followUps)．前もって求めた点数があれば使い，無ければ求める．
    /// 採点が遅い環境では求めない: 候補を見て選ぼうとしているあいだに並びが変わり，番号キーなどで違う候補を選んでしまうため
    func scored(_ segment: SegmentLattice.Segment, reading: String, context: SegmentContext) -> SegmentLattice.Segment {
        guard segment.awaitsScoring else { return segment }
        var result = reranked(segment, reading: reading, context: context, computes: scorer?.prefersPrecomputedScores != true)
        result.awaitsScoring = false
        result.candidates = placingExactWords(result.candidates, segment: segment, reading: reading)
        result.candidates = placingEmoji(result.candidates, segment: result, reading: reading)
        result.choice = Self.choice(of: segment, in: result.candidates)
        return result
    }

    /// 2 番目から後ろを点数の順にする．前もって求めた点数があれば使い，無ければ computes のときだけ求める．
    /// 並べ替えたか，比べる候補が無ければ awaitsScoring を外す
    private func reranked(_ segment: SegmentLattice.Segment, reading: String, context: SegmentContext, computes: Bool) -> SegmentLattice.Segment {
        guard segment.awaitsScoring else { return segment }
        var result = segment
        guard let scorer else {
            result.awaitsScoring = false
            return result
        }
        let slice = String(reading.dropFirst(segment.readingStart).prefix(segment.readingLength))
        let texts = CandidateReranking.textsToScore(segment.candidates, adding: [], readingCount: segment.readingLength)
        let values: [Double?]
        if texts.isEmpty {
            result.awaitsScoring = false
            return result
        } else if let cached = scorer.cachedScores(of: texts, reading: slice, before: context.before, after: context.after) {
            values = cached
        } else if computes {
            values = scorer.scores(of: texts, reading: slice, before: context.before, after: context.after)
        } else {
            return result
        }
        let table = Dictionary(zip(texts, values), uniquingKeysWith: { first, _ in first })
        let score: (String) -> Double? = { table[$0] ?? nil }
        // 利用者が候補を動かしたあとなら，選んでいる候補とそれより前は動かさず，後ろだけを並べ替える．読み直しで入れた別の表記も動かさない
        var last = max(segment.pinnedAlternatives, segment.candidates.lastIndex(where: \.keepsPlace) ?? 0)
        if case .candidate(let selected) = segment.choice { last = max(last, selected) }
        if last > 0, segment.candidates.indices.contains(last) {
            let tail = CandidateReranking.reranked(Array(segment.candidates[last...]), adding: [], readingCount: segment.readingLength, score: score)
            result.candidates = Array(segment.candidates[..<last]) + tail
        } else {
            result.candidates = CandidateReranking.reranked(segment.candidates, adding: [], readingCount: segment.readingLength, score: score)
        }
        result.awaitsScoring = false
        return result
    }

    /// 並べ替えで第 1 候補が変わったら，その語と合わなくなった絵文字を除き(家に帰る → 🐸 を出さない)，
    /// 押し下げた絵文字を置き場所に置き直す(上の枝と重なる候補を除いたあとの位置で数える)
    private func placingEmoji(_ candidates: [Candidate], segment: SegmentLattice.Segment, reading: String) -> [Candidate] {
        guard let emojiPlacement else { return candidates }
        let slice = String(reading.dropFirst(segment.readingStart).prefix(segment.readingLength))
        return emojiPlacement.placed(converter.keepingRelevantEmoji(candidates, reading: slice))
    }

    /// 読みの全体が一致する辞書の語を前に集める．利用者が候補を動かしたあとは，見えている並びを変えないよう何もしない
    private func placingExactWords(_ candidates: [Candidate], segment: SegmentLattice.Segment, reading: String) -> [Candidate] {
        if case .candidate(let selected) = segment.choice, selected > 0 { return candidates }
        let slice = String(reading.dropFirst(segment.readingStart).prefix(segment.readingLength))
        // 再変換の別の読みの候補(2 番目から)は動かさず，そのあとに集める
        let others = candidates.dropFirst().prefix { $0.origin == .otherReading }
        let placed = exactWords?.placed(Array(candidates.prefix(1) + candidates.dropFirst(1 + others.count)), reading: slice, isWholeInput: slice.count == reading.count)
        return placed.map { Array($0.prefix(1) + others + $0.dropFirst()) } ?? candidates
    }

    /// 選んでいた候補を，並べ替えたあとの並びでも選ぶ
    private static func choice(of segment: SegmentLattice.Segment, in candidates: [Candidate]) -> SegmentLattice.Segment.Choice {
        if case .candidate(let index) = segment.choice, segment.candidates.indices.contains(index),
            let moved = candidates.firstIndex(where: { $0.text == segment.candidates[index].text }) {
            return .candidate(moved)
        }
        return segment.choice
    }

    /// 文節を作る位置と長さと幹の文字(build が文節ごとに使う)
    private struct ClausePlan {
        var start: Int
        var length: Int
        var preferred: String?
    }

    /// 候補を求める前の文節．幹は見えている文の文字(無ければ読みのかな)にする
    private func pendingSegment(_ plan: ClausePlan, reading: String) -> SegmentLattice.Segment {
        let slice = String(reading.dropFirst(plan.start).prefix(plan.length))
        let trunk = plan.preferred.map { Candidate(text: $0, readingCount: plan.length, origin: .sentencePart) }
            ?? Candidate(text: slice, readingCount: plan.length, origin: .variant(.hiragana))
        let typedKana = romajiReading?(plan.start..<(plan.start + plan.length))
        return SegmentLattice.Segment(readingStart: plan.start, readingLength: plan.length, candidates: [trunk],
                                      variants: variants(of: typedKana ?? slice, readingCount: plan.length), isConfident: true, isPending: true)
    }

    /// 語の並びで文節に分ける．区切りは Zenzai を使わない変換の語の並びから決め(Zenzai が書き換えた候補は語の区切りを持たないことがある)，
    /// 文節ごとに見せる文字は，ライブ変換で見えている文(sentence)と合うものを選ぶ．文節が 1 つにしかならなければ nil
    /// - Parameter offset: reading の先頭が読み全体の何文字目か(makeSegment)
    ///   isPart: reading が，読み全体の一部か(makeSegment)
    private func clauseSegments(of reading: String, sentence: Candidate?, offset: Int? = 0, isPart: Bool = false) -> [SegmentLattice.Segment]? {
        clauseSegmentMakers(of: reading, sentence: sentence, offset: offset, isPart: isPart)?.map { $0() }
    }

    /// 文節ごとに，その文節を作る手順．文節が 1 つにしかならなければ nil
    private func clauseSegmentMakers(of reading: String, sentence: Candidate?, offset: Int? = 0, isPart: Bool = false) -> [() -> SegmentLattice.Segment]? {
        clausePlan(of: reading, sentence: sentence)?.map { plan in
            { [self] in makeSegment(start: plan.start, length: plan.length, reading: reading, preferred: plan.preferred, offset: offset, isPart: isPart) }
        }
    }

    /// 文節の位置と長さと幹の文字．語の並びで分けて文節が 1 つにしかならなければ nil．
    /// 幹の文字をつなぐと，見えている文(sentence)になる(Space を押したときに，見えている字を変えない)
    private func clausePlan(of reading: String, sentence: Candidate?) -> [ClausePlan]? {
        let whole = [ClausePlan(start: 0, length: reading.count, preferred: sentence?.text)]
        // 読み全体を 1 つの表現として読むもの(計算・郵便番号・日付・単位．KanaKanjiConverting.readsAsWhole)は分けない．
        // 結果の字は読みのどこに当たるか決まらないので，読みの語の並びで分けると，字が意味の無い所で切れる(「1200*3=」の 3600 が「3｜600」)．
        // 分けると，読み全体から求める候補(「10いんち」の 25.4cm)も出せない
        if converter.readsAsWhole(reading) { return whole }
        // 打ったとおりに入れて見せている字(アドレス・色の値)も，変換した文ではないので分けない(「https｜:｜/｜/」)
        if case .variant = sentence?.origin, sentence?.text == reading { return whole }
        let fromSentence = sentence.map { ClauseSplitter.clauses(of: $0.words, reading: reading, modern: !usesBaselineClauses) } ?? []
        // 文の語の並びが，読みと字の全体を覆っているか
        let coversSentence = fromSentence.count > 1 && fromSentence.reduce(0, { $0 + $1.readingCount }) == reading.count
            && fromSentence.map(\.text).joined() == sentence?.text
        let clauses: [ClauseSplitter.Clause]
        if coversSentence, !cutsWord(fromSentence, reading: reading) {
            clauses = fromSentence
        } else {
            let words = converter.segmentationWords(for: reading)
            let plain = ClauseSplitter.clauses(of: words, reading: reading, modern: !usesBaselineClauses)
            // 2 つ以上の語が 1 つの文節にまとまると分かったら，それに従う(「3｜回」「シャン｜ブー」と切り直さない)．
            // 1 語だけのときは，句がそのまま 1 語になっていることがあるので，区切りを文節の候補で決める(segments)
            if plain.count == 1, words.count > 1, plain[0].readingCount == reading.count { return whole }
            guard plain.count > 1, plain.reduce(0, { $0 + $1.readingCount }) == reading.count else { return nil }
            let text = sentence?.text ?? reading
            if let aligned = align(plain, reading: reading, sentence: text) {
                clauses = aligned
            } else if coversSentence, let sentence {
                // Zenzai を使わない変換の区切りに，見えている文の字が合わない(言語モデルで並べ直した文や左の文脈で変わった文は，
                // 語の切れ目の位置も違うことがある．あすはやく → 明日｜早く と 明日は｜約)．その区切りのまま文節ごとの第 1 候補を
                // 見せると，Space を押したときに見えている字が変わる．文の語の並びから読みと字の位置の対応が分かるので，
                // 文の語の並びの区切りで分ける(文節をまとめて数を減らさない)．熟語の途中の区切りだけはやめる
                clauses = joiningSplitWords(fromSentence, pieces: ClauseSplitter.pieces(of: sentence.words, reading: reading, modern: !usesBaselineClauses), reading: reading)
            } else {
                clauses = matching(plain, reading: reading, sentence: text)
            }
            guard clauses.count > 1 else { return nil }
        }
        var position = 0
        return clauses.map { clause in
            let start = position
            position += clause.readingCount
            return ClausePlan(start: start, length: clause.readingCount, preferred: clause.text.isEmpty ? nil : clause.text)
        }
    }

    /// 読み全体の第 1 候補(見えている文)の文節の位置と長さと字．分岐図と同じ区切りにする(読み直しで文節ごとに比べるため)．
    /// 文節が 1 つにしかならないか，字を割り当てられない文節があれば nil
    func clauses(of reading: String) -> [ClauseDisagreement.Clause]? {
        clauses(of: reading, sentence: sentence(for: reading))
    }

    /// 見えている文(sentence)が分かっているときの文節の位置と長さと字
    func clauses(of reading: String, sentence: Candidate?) -> [ClauseDisagreement.Clause]? {
        guard let plan = clausePlan(of: reading, sentence: sentence), plan.count > 1 else { return nil }
        var result: [ClauseDisagreement.Clause] = []
        for clause in plan {
            guard let text = clause.preferred else { return nil }
            result.append(ClauseDisagreement.Clause(start: clause.start, count: clause.length, text: text))
        }
        return result
    }

    /// Zenzai が書き換えた文の語の並びが，語の途中で切れているか(てんきですね → 天｜気ですね)．切れていれば，その区切りは使わず，
    /// Zenzai を使わない変換の語の並びで分ける．字だけで語の途中と見える区切り(1 字の漢字どうし)でも，
    /// Zenzai を使わない変換の語の切れ目と同じ読みの位置なら語の境とみる(にはいえでるから → 家｜出るから．
    /// 捨てると，何も変換しない Zenzai なしの語の並び「はいえ｜でるから」の長さに「家出｜るから」が当たる)
    private func cutsWord(_ clauses: [ClauseSplitter.Clause], reading: String) -> Bool {
        var position = 0
        var suspicious: [Int] = []
        for (clause, next) in zip(clauses, clauses.dropFirst()) {
            position += clause.readingCount
            if SegmentSplitter.cutsWord(before: clause.text, after: next.text) { suspicious.append(position) }
        }
        guard !suspicious.isEmpty else { return false }
        let boundaries = Set(converter.segmentationWords(for: reading).reduce(into: [Int]()) { $0.append(($0.last ?? 0) + $1.readingCount) })
        return !suspicious.allSatisfy(boundaries.contains)
    }

    /// 見えている文の語の並びの文節(clauses)のうち，字だけで語の途中と見える区切り(SegmentSplitter.cutsWord．量子｜系との)で，
    /// 区切りをまたぐ語句の並びが辞書に 1 語としてあるもの(量子系)を，前の文節につなぐ(熟語を 2 つの文節に分けない)．
    /// 辞書に無い並び(明日｜早く)はつながない．pieces は文節にまとめる前の語句の並び(ClauseSplitter.pieces)
    private func joiningSplitWords(_ clauses: [ClauseSplitter.Clause], pieces: [ClauseSplitter.Clause], reading: String) -> [ClauseSplitter.Clause] {
        // 語句が始まる読みの位置
        let starts = pieces.reduce(into: [0]) { $0.append(($0.last ?? 0) + $1.readingCount) }
        var result: [ClauseSplitter.Clause] = []
        var position = 0
        for clause in clauses {
            defer { position += clause.readingCount }
            if let last = result.last, SegmentSplitter.cutsWord(before: last.text, after: clause.text),
                let index = starts.firstIndex(of: position), splitsWord(pieces, before: index, starts: starts, reading: reading) {
                result[result.count - 1] = Self.joined(last, clause)
            } else {
                result.append(clause)
            }
        }
        return result
    }

    /// index 番目の語句の前の区切りをまたぐ語句の並び(前後 1 つずつか，どちらかを 2 つ)が，辞書に 1 語としてあるか．
    /// その並びの読みだけを変換した候補に，同じ字の 1 語の候補があるかで見る
    private func splitsWord(_ pieces: [ClauseSplitter.Clause], before index: Int, starts: [Int], reading: String) -> Bool {
        guard index >= 1, index < pieces.count else { return false }
        let spans = [index - 1...index] + (index >= 2 ? [index - 2...index] : []) + (index + 1 < pieces.count ? [index - 1...index + 1] : [])
        return spans.contains { span in
            let text = pieces[span].map(\.text).joined()
            let length = starts[span.upperBound + 1] - starts[span.lowerBound]
            let slice = String(reading.dropFirst(starts[span.lowerBound]).prefix(length))
            return converter.segmentCandidates(for: slice).contains { $0.text == text && $0.readingCount == length && $0.words.count == 1 }
        }
    }

    /// build が文節ごとに求める候補を，1 文節ずつ前もって求める手順．変換器が読みごとに候補をためるので，あとの build が速くなる．
    /// 打鍵が止まったあいだに 1 つずつ動かし，次のキーが来たらやめる(長い文で Space から分岐図が出るまでを短くする)
    func warmingSteps(reading: String) -> [@MainActor () -> Void] {
        let sentence = sentence(for: reading)
        return (clauseSegmentMakers(of: reading, sentence: sentence) ?? []).map { make in { _ = make() } }
    }

    /// warmingSteps と同じく文節ごとに候補を求める手順に，その文節の読みを添えたもの(一覧で，求め終えた文節を覚えるのに使う)
    func segmentWarmingSteps(reading: String) -> [(slice: String, make: () -> Void)] {
        let sentence = sentence(for: reading)
        return (clausePlan(of: reading, sentence: sentence) ?? []).map { plan in
            (slice: String(reading.dropFirst(plan.start).prefix(plan.length)),
             make: { [self] in _ = makeSegment(start: plan.start, length: plan.length, reading: reading, preferred: plan.preferred) })
        }
    }

    /// 文節(読みの start から length 文字)の字になれるもの．Zenzai を使わない変換がその文節に付けた字(plain)，その読みの候補，
    /// 読みのかなそのもの．長いものから並べる(「天気ですね」と「天気」のように前の部分が重なるとき，長いほうを先に試す)
    private func clauseTexts(start: Int, length: Int, reading: String, plain: String) -> [String] {
        let slice = String(reading.dropFirst(start).prefix(length))
        let texts = [plain] + converter.candidates(for: slice).filter { $0.readingCount == length }.map(\.text) + [slice, KanaWidth.katakana(from: slice)]
        return texts.filter { !$0.isEmpty }.sorted { $0.count > $1.count }
    }

    /// Zenzai を使わない変換の文節(plain)に，文(sentence)の文字を先頭から割り当てる．
    /// 各文節の字になれるもの(clauseTexts)のうち文の続きと一致するものを，その文節の見せる文字にする．
    /// 合わない文節があるか，文の字が余れば nil
    private func align(_ plain: [ClauseSplitter.Clause], reading: String, sentence: String) -> [ClauseSplitter.Clause]? {
        var rest = Substring(sentence)
        var position = 0
        var result: [ClauseSplitter.Clause] = []
        for clause in plain {
            let texts = clauseTexts(start: position, length: clause.readingCount, reading: reading, plain: clause.text)
            guard let match = texts.first(where: { rest.hasPrefix($0) }) else { return nil }
            rest = rest.dropFirst(match.count)
            position += clause.readingCount
            result.append(ClauseSplitter.Clause(text: match, readingCount: clause.readingCount))
        }
        return rest.isEmpty ? result : nil
    }

    /// 先頭からの割り当て(align)が合わなかった文を，合う文節がいちばん多くなるように割り当てる(合う文節は文の途中からでも探す)．
    /// 合わない文節には，前後の合った文節のあいだに残った字を入れる(文節の数は変えない)．合わない文節が続く所だけは，
    /// 文節どうしの境が字のどこに当たるか分からないので，1 つの文節にまとめる．字をつなぐと必ず文になる
    /// (合わない文節を文節ごとの第 1 候補にすると，Space を押したときに見えている文と違う字になる)
    private func matching(_ plain: [ClauseSplitter.Clause], reading: String, sentence: String) -> [ClauseSplitter.Clause] {
        let text = Array(sentence)
        var start = 0
        let options: [[[Character]]] = plain.map { clause in
            defer { start += clause.readingCount }
            return clauseTexts(start: start, length: clause.readingCount, reading: reading, plain: clause.text).map { Array($0) }
        }
        // cost[i][q]: 先頭の i 文節に文の先頭の q 字を割り当てたときの，合わない文節の数のいちばん小さい値．
        // from[i][q]: そのとき i 番目の文節が始まる字の位置と，その文節が合ったかどうか
        let unreachable = Int.max
        var cost = Array(repeating: Array(repeating: unreachable, count: text.count + 1), count: plain.count + 1)
        var from = Array(repeating: Array(repeating: (position: 0, matched: false), count: text.count + 1), count: plain.count + 1)
        cost[0][0] = 0
        for index in plain.indices {
            for position in 0...text.count where cost[index][position] != unreachable {
                let base = cost[index][position]
                for option in options[index] where text[position...].starts(with: option) && base < cost[index + 1][position + option.count] {
                    cost[index + 1][position + option.count] = base
                    from[index + 1][position + option.count] = (position, true)
                }
                for end in position...text.count where base + 1 < cost[index + 1][end] {
                    cost[index + 1][end] = base + 1
                    from[index + 1][end] = (position, false)
                }
            }
        }
        var pieces: [(clause: ClauseSplitter.Clause, matched: Bool)] = []
        var end = text.count
        for index in plain.indices.reversed() {
            let step = from[index + 1][end]
            let clause = ClauseSplitter.Clause(text: String(text[step.position..<end]), readingCount: plain[index].readingCount)
            // 合わない文節が続く所は 1 つにまとめる
            if let next = pieces.first, !next.matched, !step.matched {
                pieces[0].clause = Self.joined(clause, next.clause)
            } else {
                pieces.insert((clause, step.matched), at: 0)
            }
            end = step.position
        }
        // 字が残らなかった文節は，見せる字が無いので隣の文節にまとめる
        return pieces.map(\.clause).reduce(into: []) { result, clause in
            if let last = result.last, last.text.isEmpty || clause.text.isEmpty {
                result[result.count - 1] = Self.joined(last, clause)
            } else {
                result.append(clause)
            }
        }
    }

    private static func joined(_ first: ClauseSplitter.Clause, _ second: ClauseSplitter.Clause) -> ClauseSplitter.Clause {
        ClauseSplitter.Clause(text: first.text + second.text, readingCount: first.readingCount + second.readingCount)
    }

    /// 注目している文節の長さを 1 文字短く・長くしたら，その文節が何になるか(分岐図の足元に「⇧← 入れ　⇧→ 入れると」と見せる)．
    /// 押す前に結果が分かれば，文節の長さを試しに変えて戻す手間が要らない
    /// 分岐図を出すたびに求めるので，長さを変えた文節だけを作る(後ろの文節は作り直さない．resize と同じ 1 段目になる)
    func resizePreview(_ lattice: SegmentLattice, reading: String) -> (shorter: String?, longer: String?) {
        (resizedText(lattice, reading: reading, longer: false), resizedText(lattice, reading: reading, longer: true))
    }

    /// 注目している文節を 1 文字短く(longer が false)・長くしたときの文節の字．そうできなければ nil
    func resizedText(_ lattice: SegmentLattice, reading: String, longer: Bool) -> String? {
        let segment = lattice.focused
        let length = segment.readingLength + (longer ? 1 : -1)
        guard length >= 1, segment.readingStart + length <= reading.count else { return nil }
        return makeSegment(start: segment.readingStart, length: length, reading: reading, preferred: nil).selected.text
    }

    /// 注目している文節の終わりを，前(grow が false)か次(true)の語の切れ目に動かす．
    /// 語の切れ目は Zenzai を使わない変換の語の並び(segmentationWords)から求める．切れ目が無ければ 1 文字動かす
    func resizeToWord(_ lattice: SegmentLattice, grow: Bool, reading: String, nearby: Bool = false) -> SegmentLattice {
        let segment = lattice.focused
        let end = segment.readingStart + segment.readingLength
        let boundaries = wordBoundaries(of: reading)
        let target = grow
            ? boundaries.first { $0 > end } ?? min(end + 1, reading.count)
            : boundaries.last { $0 > segment.readingStart && $0 < end } ?? max(end - 1, segment.readingStart + 1)
        return resize(lattice, segmentAt: lattice.focusedIndex, to: target - segment.readingStart, reading: reading, nearby: nearby)
    }

    /// 語の切れ目の位置(読みの先頭からの文字数)．語の並びが読み全体を覆わなければ空
    func wordBoundaries(of reading: String) -> [Int] {
        let words = converter.segmentationWords(for: reading)
        var position = 0
        let boundaries = words.map { word -> Int in
            position += word.readingCount
            return position
        }
        return position == reading.count ? boundaries : []
    }

    /// 打ち間違いを直したとき，直した部分を含む文節の 2 番目に，打ったままの読みの候補を入れる．
    /// 打ち間違いと決めつけず，分岐図の中で直した文と打ったままの文のどちらも選べるようにするため．
    /// 直した部分が複数の文節にまたがるときは，それらを 1 つの文節にまとめてから入れる
    func addingTyped(_ lattice: SegmentLattice, typedReading: String, reading: String) -> SegmentLattice {
        addingAlternatives(lattice, otherReading: typedReading, reading: reading, origin: .asTyped)
    }

    /// 打ち間違いを「もしかして」と示しているとき，直した部分を含む文節の 2 番目に，直した読みの候補を入れる．
    /// 文全体を直さず，その文節だけ直す・直さないを選べるようにするため．
    /// 直す範囲は，案内(「もしかして「釣った」」)と同じく，直した読みの文節にする．語で切ると「釣っ｜た」の「つっ」だけになり，
    /// 打ったままの読みの文節が「つつ｜他魚が」のように違う所で切れているとき，選んでも直らない候補が並ぶ
    func addingCorrection(_ lattice: SegmentLattice, correctedReading: String, reading: String) -> SegmentLattice {
        addingAlternatives(lattice, otherReading: correctedReading, reading: reading, origin: .correction, widensToClause: true)
    }

    /// 再変換で，選んだ文字に別の読み(「君」の きみ)もあるとき，読みの違う部分を含む文節に，その読みの候補を入れる．
    /// どの読みで打った文字かは分からないので，読みごとの上位(otherReadingLeads)を先の読みから順に 2 番目から並べ，残りは末尾に置く
    func addingOtherReadings(_ lattice: SegmentLattice, otherReadings: [String], reading: String) -> SegmentLattice {
        var result = lattice
        var leads: [String] = []
        for other in otherReadings {
            let shown = Set(result.segments.flatMap { $0.candidates.map(\.text) })
            result = addingAlternatives(result, otherReading: other, reading: reading, origin: .otherReading, count: 0, includesKana: false)
            let added = result.segments.flatMap(\.candidates).filter { $0.origin == .otherReading && !shown.contains($0.text) }
            leads += Self.otherReadingLeads(added).map(\.text)
        }
        for index in result.segments.indices {
            var segment = result.segments[index]
            guard let first = segment.candidates.first else { continue }
            let rest = segment.candidates.dropFirst()
            let front = leads.compactMap { text in rest.first { $0.origin == .otherReading && $0.text == text } }
            guard !front.isEmpty else { continue }
            segment.candidates = [first] + front + rest.filter { candidate in !front.contains { $0.text == candidate.text } }
            segment.pinnedAlternatives = front.count
            result.segments[index] = segment
        }
        return result
    }

    /// 別の読みの候補のうち，上のほうに出すもの．カタカナにしただけの候補は末尾に回す
    static func otherReadingLeads(_ candidates: [Candidate]) -> [Candidate] {
        Array(candidates.filter { !$0.text.allSatisfy { KanaWidth.isKatakana($0) || $0 == "ー" } }.prefix(DefaultSettings.typedAlternativeCount))
    }

    /// 英単語にした語(「demo」)を含む文節の 2 番目から，打ったキーをローマ字として読んだかな(でも)の候補を入れる．
    /// 前の語から英語と見分けても，日本語のつもりで打ったときに選び直せるようにするため．かなの字種は上の枝にあるので入れない
    /// ローマ字として読んだかなが日本語らしくないとき(「git」+「を」→ ぎとぉ)は入れない(文節もまとめない)．
    /// その候補は，文節を作るとき(makeSegment)に末尾に並べてある
    func addingRomajiReading(_ lattice: SegmentLattice, romajiReading: String, reading: String) -> SegmentLattice {
        addingAlternatives(lattice, otherReading: romajiReading, reading: reading, origin: .romajiReading,
                           count: DefaultSettings.romajiReadingCandidateCount, includesKana: false, onlyJapanese: true)
    }

    /// 読み直しで変換が分かれた文節(読みの start から length 文字)の 2 番目から別の表記を入れ，迷う文節にする．chosen があればそれを選ぶ．
    /// 同じ位置と長さの文節が無ければ(区切りが変わったとき)何もしない
    func addingAlternatives(_ lattice: SegmentLattice, start: Int, length: Int, texts: [String], chosen: String?, reading: String) -> SegmentLattice {
        guard let index = lattice.segments.firstIndex(where: { $0.readingStart == start && $0.readingLength == length }) else { return lattice }
        var segment = filled(lattice.segments[index], reading: reading)
        guard let first = segment.candidates.first else { return lattice }
        // エンジンの候補に同じ表記があれば，それを動かす(確定したときに学習に渡せるように)
        let added = texts.filter { $0 != first.text }.map { text in
            segment.candidates.first { $0.text == text } ?? Candidate(text: text, readingCount: length, origin: .sentencePart)
        }
        segment.candidates = [first] + added + segment.candidates.dropFirst().filter { candidate in !added.contains { $0.text == candidate.text } }
        segment.pinnedAlternatives = max(segment.pinnedAlternatives, added.count)
        segment.isConfident = false
        segment.confidenceGap = min(segment.confidenceGap, 0)
        if let chosen, let position = segment.candidates.firstIndex(where: { $0.text == chosen }) {
            segment.choice = .candidate(position)
            segment.isDecided = true
        }
        var result = lattice
        result.segments[index] = segment
        return result
    }

    /// かなが日本語として読めるか(変換のもっともらしさ)．英語か日本語かを見分けるときと同じ下限を使う(WordLanguageJudge)
    func readsAsJapanese(_ kana: String) -> Bool {
        !kana.isEmpty && converter.plausibility(of: kana) / Double(kana.count) >= DefaultSettings.minimumJapanesePlausibilityPerCharacter
    }

    /// 読みの一部が違う別の読み(otherReading)の候補を，違う部分を含む文節に入れる．
    /// 違う部分は別の読みの語の区切りまで広げ(「うぶんと」の「と」を直す前の「うぶんつ」全体)，複数の文節にまたがるときは 1 つにまとめる．
    /// 別の読みの候補は，上から count 個を 2 番目から入れ，残りは末尾に並べる．どちらの読みにするかは利用者が選ぶので，候補を絞らない．
    /// includesKana なら別の読みのかなそのものも入れる．onlyJapanese なら，別の読みの違う部分が日本語として読めるときだけ入れる
    /// 読みの頭が英語の辞書の語でもあるとき(「time」+「で」→ ちめで)，その語を含む文節の offset 番目に，英単語にした候補(time)を入れる．
    /// 日本語か英語かを決めつけず，日本語を先に見せたまま英単語も選べるようにするため．
    /// 入れるのは英単語にした読みそのものだけ(その読みを変換した候補は並べない)
    func addingEnglishWord(_ lattice: SegmentLattice, englishReading: String, reading: String, offset: Int) -> SegmentLattice {
        addingAlternatives(lattice, otherReading: englishReading, reading: reading, origin: .asTyped, count: 0, offset: offset, appendsRest: false,
                           keepsConfidence: true)
    }

    private func addingAlternatives(_ lattice: SegmentLattice, otherReading: String, reading: String, origin: CandidateOrigin,
                                    count: Int = DefaultSettings.typedAlternativeCount, includesKana: Bool = true,
                                    onlyJapanese: Bool = false, offset: Int = 1, appendsRest: Bool = true,
                                    keepsConfidence: Bool = false, widensToClause: Bool = false) -> SegmentLattice {
        let typed = Array(otherReading), corrected = Array(reading)
        guard let changed = CorrectedSpan.changedRange(from: otherReading, to: reading) else { return lattice }
        let delta = typed.count - corrected.count
        let word = wordRange(in: otherReading, covering: changed.lowerBound..<(changed.upperBound + delta), widensToClause: widensToClause)
        if onlyJapanese, word.upperBound <= typed.count, !readsAsJapanese(String(typed[word])) { return lattice }
        let prefix = word.lowerBound, changedEnd = max(word.upperBound - delta, changed.upperBound)
        guard let first = lattice.segments.firstIndex(where: { $0.readingStart + $0.readingLength > prefix }),
            let last = lattice.segments.lastIndex(where: { $0.readingStart < changedEnd }) else { return lattice }
        var result = lattice
        if last > first { result = merging(result, from: first, through: last, reading: reading) }
        // 足す候補を，あとで候補を求め直して消さないよう，先にこの文節の候補を求める
        var segment = filled(result.segments[first], reading: reading)
        let start = segment.readingStart, length = segment.readingLength
        // 文節の読みの，直した部分を打ったままの読みに置き換える
        let typedEnd = start + length + delta
        guard start <= prefix, typedEnd > start, typedEnd <= typed.count else { return lattice }
        let typedSlice = String(typed[start..<typedEnd])
        // 打ったままの読みの絵文字は入れない(絵文字は今の読みのものを置き場所に置く)
        let pool = converter.candidates(for: typedSlice).filter { $0.readingCount == typedSlice.count && $0.commandID == nil && $0.origin != .emoji }
            .map { Candidate(text: $0.text, readingCount: length, origin: origin) }
        var additions = Array(pool.prefix(count))
        if includesKana {
            additions.append(Candidate(text: typedSlice, readingCount: length, origin: origin))
        } else {
            // かなの字種は上の枝にあるので，下の枝に重ねて出さない(makeSegment と同じ)
            let variantTexts = Set(segment.variants.map(\.text))
            additions.removeAll { variantTexts.contains($0.text) }
        }
        for (index, candidate) in additions.enumerated() where !segment.candidates.contains(where: { $0.text == candidate.text }) {
            segment.candidates.insert(candidate, at: min(offset + index, segment.candidates.count))
        }
        if appendsRest {
            for candidate in pool.dropFirst(count) where !segment.candidates.contains(where: { $0.text == candidate.text }) {
                segment.candidates.append(candidate)
            }
        }
        if !keepsConfidence {
            segment.isConfident = false
            segment.confidenceGap = -.infinity
        }
        result.segments[first] = placingEmoji(segment)
        return result
    }

    /// first から last までの文節を 1 つにまとめる．幹は，まとめる前に見えていた字をつないだものにし，後ろの文節はそのまま残す
    /// (長さを変えるとき(resize)のように後ろを分け直すと，Space を押したときに見えている文と違う字になる)
    private func merging(_ lattice: SegmentLattice, from first: Int, through last: Int, reading: String) -> SegmentLattice {
        let merged = lattice.segments[first...last]
        // 字をまだ決めていない文節(幹が読みのかなのまま)があれば，まとめた読みの第 1 候補を幹にする
        let shown = merged.contains { $0.isPending && $0.candidates.first?.origin != .sentencePart } ? nil : merged.map(\.selected.text).joined()
        let segment = makeSegment(start: lattice.segments[first].readingStart, length: merged.reduce(0, { $0 + $1.readingLength }),
                                  reading: reading, preferred: shown)
        return SegmentLattice(segments: Array(lattice.segments.prefix(first)) + [segment] + lattice.segments.dropFirst(last + 1), focusedIndex: first)
    }

    /// 文節の候補の絵文字を置き場所(emojiPlacement)に置き直す．選んでいる候補は置き直したあとも選んだまま
    private func placingEmoji(_ segment: SegmentLattice.Segment) -> SegmentLattice.Segment {
        guard let emojiPlacement else { return segment }
        var result = segment
        result.candidates = emojiPlacement.placed(segment.candidates)
        if case .candidate(let index) = segment.choice, segment.candidates.indices.contains(index),
            let moved = result.candidates.firstIndex(where: { $0.text == segment.candidates[index].text }) {
            result.choice = .candidate(moved)
        }
        return result
    }

    /// reading の range を，reading の語(widensToClause なら文節)の区切りまで広げた範囲．語の並びが読み全体を覆わなければ range のまま
    private func wordRange(in reading: String, covering range: Range<Int>, widensToClause: Bool = false) -> Range<Int> {
        var boundaries = [0] + wordBoundaries(of: reading)
        if widensToClause, boundaries.count > 1 {
            boundaries = [0]
            for clause in ClauseSplitter.clauses(of: converter.segmentationWords(for: reading), reading: reading) {
                boundaries.append((boundaries.last ?? 0) + clause.readingCount)
            }
        }
        guard boundaries.count > 1, range.lowerBound <= range.upperBound else { return range }
        let start = boundaries.last { $0 <= range.lowerBound } ?? range.lowerBound
        let end = boundaries.first { $0 >= range.upperBound } ?? range.upperBound
        return start..<end
    }

    /// index の文節の読みを slice に替える(その場で打ち直す)．ほかの文節は選んだ候補ごと残し，後ろの文節は位置だけずらす．
    /// slice はその読みだけで文節に分ける(長く打ち直せば 2 つ以上の文節になる)．slice が空なら文節を消す．
    /// 注目は打ち直した文節の先頭(消したときは次の文節)に置く
    func replacing(_ lattice: SegmentLattice, segmentAt index: Int, with slice: String) -> SegmentLattice {
        let old = lattice.segments[index]
        let delta = slice.count - old.readingLength
        var replaced: [SegmentLattice.Segment] = []
        if !slice.isEmpty {
            let sentence = converter.candidates(for: slice).first { $0.readingCount == slice.count }
            // 打ち直した読みは，打ったキーと対応しないので，ローマ字として読み直した候補は足さない(offset: nil)
            let isPart = lattice.segments.count > 1
            replaced = (clauseSegments(of: slice, sentence: sentence, offset: nil, isPart: isPart)
                ?? segments(of: slice, from: 0, sentence: sentence?.text, offset: nil, isPart: isPart)).map { segment in
                var segment = segment
                segment.readingStart += old.readingStart
                return segment
            }
        }
        let after = lattice.segments.dropFirst(index + 1).map { segment in
            var segment = segment
            segment.readingStart += delta
            return segment
        }
        let segments = Array(lattice.segments.prefix(index)) + replaced + after
        return SegmentLattice(segments: segments, focusedIndex: min(index, max(segments.count - 1, 0)))
    }

    /// 利用者が入れた区切り(読みの先頭からの文字数)で，必ず文節を分ける
    func splitting(_ lattice: SegmentLattice, at boundaries: [Int], reading: String) -> SegmentLattice {
        var result = lattice
        for boundary in boundaries.sorted() where boundary > 0 && boundary < reading.count {
            guard let index = result.segments.firstIndex(where: { $0.readingStart < boundary && boundary < $0.readingStart + $0.readingLength }) else { continue }
            result = resize(result, segmentAt: index, to: boundary - result.segments[index].readingStart, reading: reading)
        }
        return result
    }

    /// index の文節の長さを length に変え，それより後ろを分け直す(Shift+←→)．
    /// 分け直したあとも読みの範囲が同じ文節は，利用者が選び直したものを残す(人が決めた文節は書き換えない)．
    /// nearby なら，新しい区切りより後ろで終わる文節を DefaultSettings.resizeResegmentedSegments 個分までだけ，Zenzai を使わずに分け直し，
    /// その先の文節は候補と選んだものをそのまま残す(残りの読みを Zenzai で全部変換し直すと，長い文の前のほうで ⇧→ を押すたびに遅くなる．
    /// CI のマシンで 0.15 秒を超えた)．残りは resegmentingRest で，打鍵の合間にこれまでと同じく読み全体で分け直す
    func resize(_ lattice: SegmentLattice, segmentAt index: Int, to length: Int, reading: String, nearby: Bool = false) -> SegmentLattice {
        let segment = lattice.segments[index]
        let available = reading.count - segment.readingStart
        let length = min(max(length, 1), available)
        guard length != segment.readingLength else { return lattice }
        var segments = Array(lattice.segments.prefix(index))
        segments.append(makeSegment(start: segment.readingStart, length: length, reading: reading, preferred: nil))
        let end = segment.readingStart + length
        let after = lattice.segments.dropFirst(index + 1)
        let windowEnd = nearby
            ? after.map { $0.readingStart + $0.readingLength }.filter { $0 > end }.dropFirst(DefaultSettings.resizeResegmentedSegments - 1).first ?? reading.count
            : reading.count
        segments += resegmented(String(reading.prefix(windowEnd)), from: end, keeping: after.filter(\.isDecided), usesZenzai: !nearby)
        segments += after.filter { $0.readingStart >= windowEnd }
        return SegmentLattice(segments: segments, focusedIndex: index)
    }

    /// index の文節より後ろを，その読みだけで分け直す(resize で nearby にしたときの残り)．利用者が選び直した文節は，読みの範囲が同じなら残す
    func resegmentingRest(_ lattice: SegmentLattice, after index: Int, reading: String) -> SegmentLattice {
        let segment = lattice.segments[index]
        var result = lattice
        result.segments = Array(lattice.segments.prefix(index + 1))
            + resegmented(reading, from: segment.readingStart + segment.readingLength, keeping: lattice.segments.dropFirst(index + 1).filter(\.isDecided))
        return result
    }

    /// start より後ろの読みを分け直した文節．読みの範囲が同じ文節が keeping にあれば，それを使う
    private func resegmented(_ reading: String, from start: Int, keeping decided: [SegmentLattice.Segment],
                             usesZenzai: Bool = true) -> [SegmentLattice.Segment] {
        following(reading, from: start, usesZenzai: usesZenzai).map { rebuilt in
            decided.first { $0.readingStart == rebuilt.readingStart && $0.readingLength == rebuilt.readingLength } ?? rebuilt
        }
    }

    /// start より後ろの読みを文節に分ける．build と同じく，その読みの第 1 候補の語の並びで区切る(clauseSegments)．
    /// 語の並びで区切れなければ，文節の候補で区切る(segments)
    /// usesZenzai が false なら，区切りと幹を Zenzai を使わない変換(segmentCandidates)で決める．
    /// Zenzai の変換は前に変換した読みの続きを引き継ぐので，あとで読みの残り全体を変換するときの結果を変えないようにする
    private func following(_ reading: String, from start: Int, usesZenzai: Bool = true) -> [SegmentLattice.Segment] {
        let rest = String(reading.dropFirst(start))
        guard !rest.isEmpty else { return [] }
        let sentence = (usesZenzai ? converter.candidates(for: rest) : converter.segmentCandidates(for: rest)).first { $0.readingCount == rest.count }
        guard let clauses = clauseSegments(of: rest, sentence: sentence, offset: start, isPart: start > 0) else {
            return segments(of: reading, from: start, sentence: sentence?.text)
        }
        return clauses.map { clause in
            var clause = clause
            clause.readingStart += start
            return clause
        }
    }

    /// - Parameter sentence: 読み全体の第 1 候補のうち，start より後ろに当たる文字列．
    ///   これを先頭から文節に切っていくので，格子の 1 段目はライブ変換の表示と同じになる
    private func segments(of reading: String, from start: Int, sentence: String?, offset: Int? = 0, isPart: Bool = false) -> [SegmentLattice.Segment] {
        var result: [SegmentLattice.Segment] = []
        var position = start
        var sentence = sentence
        while position < reading.count {
            let rest = String(reading.dropFirst(position))
            let expected = sentence ?? converter.candidates(for: rest).first { $0.readingCount == rest.count }?.text
            // 英数字の並び(「python」)の途中では切らない．エンジンの文節は英字 1 文字ずつのことがある．
            // 語の頭に来ない字(「ん」「っ」など)の前でも切らない(「ウブ｜んつ」)
            let latin = rest.prefix(while: Composition.isAlphanumeric).count
            let restCharacters = Array(rest)
            let clause = converter.clauseCandidates(for: rest)
                .filter { $0.readingCount < rest.count && $0.readingCount >= latin && expected?.hasPrefix($0.text) == true }
                .filter { ClauseSplitter.canStartClause(with: restCharacters[$0.readingCount]) }
                .min { $0.readingCount < $1.readingCount }
            let length = clause?.readingCount ?? rest.count
            result.append(makeSegment(start: position, length: length, reading: reading, preferred: clause?.text ?? expected, offset: offset, isPart: isPart))
            position += length
            sentence = clause.flatMap { clause in expected.map { String($0.dropFirst(clause.text.count)) } }
        }
        return result
    }

    /// reading の start から length 文字を 1 つの文節とし，同じ長さの候補を集める．preferred があれば先頭に置く
    /// - Parameter offset: reading の先頭が読み全体の何文字目か．英単語にした語にかかる文節に，打ったキーをローマ字として読んだ候補を足すのに使う
    ///   (romajiReading)．reading が読み全体と対応しないとき(その場で打ち直した読み)は nil
    ///   isPart: reading が，読み全体の一部か(ほかの文節の読みを除いたもの)
    private func makeSegment(start: Int, length: Int, reading: String, preferred: String?, offset: Int? = 0, isPart: Bool = false) -> SegmentLattice.Segment {
        let rest = String(reading.dropFirst(start))
        let slice = String(rest.prefix(length))
        let typedKana = offset.flatMap { romajiReading?(($0 + start)..<($0 + start + length)) }.flatMap { $0 == slice ? nil : $0 }
        var candidates: [Candidate] = []
        func append(_ candidate: Candidate) {
            if !candidates.contains(where: { $0.text == candidate.text }) { candidates.append(candidate) }
        }
        // 候補はこの文節の読みだけを，ライブ変換と別の変換の状態で Zenzai を使わずに求める(segmentCandidates)．
        // 後ろの読み全体を文節ごとにライブ変換と同じ状態で変換し直していたときは，文節ごとに状態を捨てて変換し直すので，
        // 長い文ほど Space で分岐図が出るまでが延びた(85 キーの文で 0.36 秒)．1 段目は preferred(見えている文)が受け持つ
        // コマンドの候補(R-22)は，読み全体で 1 つの文節にしたときだけ並べる．文の一部の文節で選ぶと，残りの文字の扱いが決まらないため
        let isWhole = !isPart && start == 0 && length == rest.count
        let pool = converter.segmentCandidates(for: slice).filter { $0.readingCount == length && (isWhole || $0.commandID == nil) }
        if let preferred {
            // 文全体の候補の一部はこの文節の候補に無いことがある．そのときも先頭に置く
            let first = pool.first { $0.text == preferred } ?? Candidate(text: preferred, readingCount: length, origin: .sentencePart)
            append(first)
            // 登録した語を 1 番目にしたときは，ふだんの第 1 候補(きょう → 今日)をそのすぐあとに残す
            if isWhole, first.keepsPlace, let usual = pool.first(where: { !$0.keepsPlace }) { append(usual) }
        }
        // 計算の結果と式(R-11)のように，読み全体から作って先頭に置いた候補は，先頭の語を替えた候補(「1200＊三」)より先に並べる
        pool.prefix { $0.origin == .symbol }.forEach(append)
        // 文節の先頭の語の候補に，残り(助詞・助動詞など)をつないだものも候補にする．
        // エンジンの文節全体の候補だけでは先頭の語を選び直せないことがある(ごくでしょうが → 語句でしょうが が無い)．
        // 先頭の語の候補の順(エンジンがその語をどれだけ確からしいとみたか)に先に並べ，そのあとに文節全体の候補を並べる．
        // 文節全体の候補の順は，先頭の語の読みを別の語に読み替えたもの(ごく → 石)が上に来ることがあるため
        // 同じ字のエンジンの候補(文節全体の候補)があれば，そちらを並べる(確定したときに文節ごと学習できる)
        headWordAlternatives(of: slice).forEach { alternative in append(pool.first { $0.text == alternative.text } ?? alternative) }
        pool.forEach(append)
        if candidates.isEmpty {
            append(Candidate(text: slice, readingCount: length, origin: .variant(.hiragana)))
        }
        // 計算の結果のすぐあとの式(「1+2*3=7」)は，あとの並べ替えでも動かさない
        let pinned = candidates.first?.origin == .symbol ? candidates.dropFirst().prefix { $0.origin == .symbol }.count : 0
        // 上の枝(ひらがな・カタカナ・半角カタカナ)にあるものは，下の枝に重ねて出さない．第 1 候補(幹)は残す
        let variants = variants(of: typedKana ?? slice, readingCount: length)
        let variantTexts = variants.map(\.text)
        if let typedKana {
            // 英単語にした語にかかる文節は，打ったキーをローマ字として読んだかなの変換も候補にする(「metやくちゃ」に 滅茶苦茶)．
            // 上位は 2 番目から，残りは末尾に並べる．かなそのものは上の枝に出る(variants)
            let existing = Set(candidates.map(\.text))
            let japanese = converter.segmentCandidates(for: typedKana)
                .filter { $0.readingCount == typedKana.count && $0.commandID == nil && $0.origin != .emoji }
                .filter { !variantTexts.contains($0.text) && !existing.contains($0.text) }
                .map { Candidate(text: $0.text, readingCount: length, origin: .romajiReading) }
            // 日本語らしくない読み(「git」+「を」→ ぎとぉ)の候補は，英単語の候補を押し下げないよう末尾にだけ並べる
            let front = readsAsJapanese(typedKana) ? DefaultSettings.romajiReadingCandidateCount : 0
            candidates.insert(contentsOf: japanese.prefix(front), at: min(1, candidates.count))
            candidates += japanese.dropFirst(front)
        }
        candidates = candidates.enumerated().filter { $0.offset == 0 || !variantTexts.contains($0.element.text) }.map(\.element)
        // 先頭の語を選び直した候補には，崩れた書き方(はっ再の・ソの)があるので，除く
        candidates = BrokenSpellings.cleaned(candidates)
        // 登録した語は点でなく利用者の登録で 1 番目に置くので，迷うかどうかは，ほかの候補の点で見る
        let engineCandidates = candidates.filter { $0.isFromEngine && !(isWhole && $0.keepsPlace) }
        let best = engineCandidates.first, second = engineCandidates.dropFirst().first
        let confident = SegmentLattice.isConfident(best: best, second: second)
        let gap = best.flatMap { best in second.map { best.score - $0.score } } ?? .infinity
        candidates = exactWords?.placed(candidates, reading: slice, isWholeInput: isWhole) ?? candidates
        // 読み全体の文節では，決まった位置に出す候補(登録した語・取り込んだ辞書の短縮よみ・コマンド)を，選び直した語で押し下げない
        // 文の中の文節では，登録した語もほかの候補と同じに並べ替える
        if isWhole {
            candidates = candidates.placesRestored(from: pool)
        } else {
            for index in candidates.indices { candidates[index].keepsPlace = false }
        }
        // 文節の先頭の語を選び直した候補を前に並べたので，第 1 候補(文の中の文節の字)と合わない絵文字を除き(家に帰る → 🐸 を出さない)，
        // 絵文字を置き場所に置き直す
        if let emojiPlacement { candidates = emojiPlacement.placed(converter.keepingRelevantEmoji(candidates, reading: slice)) }
        var segment = SegmentLattice.Segment(readingStart: start, readingLength: length, candidates: candidates,
                                             variants: variants, isConfident: confident, confidenceGap: gap)
        segment.pinnedAlternatives = pinned
        return segment
    }

    /// 文節の先頭の語を別の候補に変え，残りの部分はそのままつないだ候補(ごくでしょうが → 語句でしょうが・極でしょうが)．
    /// 語の区切りは Zenzai を使わない変換の語の並び(segmentationWords)から求める．語が 1 つなら作らない
    private func headWordAlternatives(of slice: String) -> [Candidate] {
        let words = converter.segmentationWords(for: slice)
        guard words.count > 1, let head = words.first, words.reduce(0, { $0 + $1.readingCount }) == slice.count else { return [] }
        let tail = words.dropFirst().map(\.text).joined()
        let headReading = String(slice.prefix(head.readingCount))
        // 先頭の語が数の途中で終わるとき(「100」「-」「0001」)は，先頭だけを別の書き方にしない(「百-0001」)
        guard !TypedDigits.continues(headReading, into: slice.dropFirst(head.readingCount)) else { return [] }
        // 先頭の語だけを文脈なしで Zenzai にかけると，ふだんの語が下がる(ごく → 語句 が見えなくなる)ので，辞書の変換の順を使う
        // 辞書の絵文字の語は使わない(語を絵文字にした候補は，読みで引いた絵文字から作る．SupplementedConverter)
        return converter.dictionaryCandidates(for: headReading)
            .filter { $0.readingCount == head.readingCount && !EmojiPlacement.containsEmoji($0.text) }
            .prefix(DefaultSettings.headWordAlternativeCount)
            .map { word in
                var candidate = Candidate(text: word.text + tail, readingCount: slice.count, origin: .combined)
                // 確定したら先頭の語を学ぶ
                candidate.learnedParts = [word]
                return candidate
            }
    }

    /// 上の枝に出す字種．エンジンが出さなくても選べるようにする
    /// 上の枝(ひらがな・カタカナ・半角カタカナ)．英語と判定して英字のまま読みに入れた語(「no」)は，
    /// ローマ字としてかなにしてから作る(上の枝で「の」「ノ」に直せるように)
    /// readingCount は文節の読みの文字数．slice が文節の読みそのものでないとき(打ったキーを読み直したかな)に渡す
    func variants(of slice: String, readingCount: Int? = nil) -> [Candidate] {
        let hiragana = Self.kana(of: slice, table: romajiTable)
        let katakana = KanaWidth.katakana(from: hiragana)
        let count = readingCount ?? slice.count
        return [
            Candidate(text: hiragana, readingCount: count, origin: .variant(.hiragana)),
            Candidate(text: katakana, readingCount: count, origin: .variant(.katakana)),
            Candidate(text: KanaWidth.halfwidthKatakana(from: katakana), readingCount: count, origin: .variant(.halfwidthKatakana)),
        ]
    }

    /// 英小文字の並びを，ローマ字としてかなにする．かなにしきれない並び(ローマ字として読めない)は英字のまま残す．
    /// 大文字を含む並び(Shift で打った「API」)は打ったとおりの英字なので変えない
    static func kana(of text: String, table: RomajiTable) -> String {
        var result = ""
        var run = ""
        func flush() {
            guard !run.isEmpty else { return }
            var composition = Composition(table: table)
            run.forEach { composition.insertRomaji($0) }
            let kana = composition.conversionReading
            result += kana.contains(where: \.isASCII) ? run : kana
            run = ""
        }
        for (index, character) in text.enumerated() {
            if character.isASCII, character.isLetter {
                run.append(character)
                let isLast = index == text.count - 1
                let next = isLast ? nil : text[text.index(text.startIndex, offsetBy: index + 1)]
                guard next.map({ $0.isASCII && $0.isLetter }) != true else { continue }
                if run.contains(where: \.isUppercase) { result += run; run = "" } else { flush() }
            } else {
                result.append(character)
            }
        }
        flush()
        return result
    }
}
