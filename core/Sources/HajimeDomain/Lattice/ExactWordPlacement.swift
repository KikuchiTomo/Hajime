/// 読みの全体が一致する辞書の語を，候補の上のほうに集める規則．
///
/// エンジンは，部品の語をつないだ候補(小物半・小物犯)を先に並べ，読みの全体が一致する辞書の語(菰野藩)をそのあとに並べる．
/// 値の低い固有名詞は 10 番目より後ろになり，辞書に語があっても選べない．
/// そこで，読みが表記の全体を表すと確かめた印のある語(値が exactWordVerifiedValue 未満)だけを，値の高い順に limit 個まで，決まった数の候補のすぐ後ろへ移す．
/// 印の無い語は，値が低くても移さない(読みと表記の合わない行が混じるため)．
/// ふだん使う語(exactWordRareValue 以上)はエンジンの順のまま動かさず，移す語はその最後の語より前には置かない
/// (「こうしょう」の 校章・工廠 を，まれな人名や地名が追い越さないように)．第 1 候補と，移さない候補どうしの順は変えない．
///
/// 動かさない候補の数は，読みの長さで変える．長い読みは一致する語がほかに無いことが多く，短い読みはふだんの語と重なりやすいため．
/// 第 1 候補が助詞や助動詞で終わる(川で・用が)ときは，名詞と助詞をつないだ別の字(側で・要が)を探していることが多いので，多めに残す
public struct ExactWordPlacement: Sendable, Equatable {
    /// 動かさない候補の数．nil なら，その長さの読みでは並べ替えない
    public struct Offsets: Sendable, Equatable {
        /// 読みが longReading 文字以上
        public var long: Int?
        /// 読みが minimumReading 文字以上 longReading 文字未満
        public var short: Int?
        /// 第 1 候補が助詞か助動詞で終わる
        public var particle: Int?

        public init(long: Int?, short: Int?, particle: Int?) {
            self.long = long
            self.short = short
            self.particle = particle
        }
    }

    /// 打った読みの全体の候補(文全体の一覧と，文節が 1 つだけのときの候補)
    public var whole: Offsets?
    /// 文の一部の文節の候補
    public var segment: Offsets?
    /// 移す語の数の上限．同じ読みの固有名詞で一覧を埋めないため
    public var limit: Int

    public init(whole: Offsets?, segment: Offsets?, limit: Int = DefaultSettings.exactWordLimit) {
        self.whole = whole
        self.segment = segment
        self.limit = limit
    }

    /// 既定の置き場所
    public static let standard = ExactWordPlacement(whole: DefaultSettings.exactWordWholeOffsets, segment: DefaultSettings.exactWordSegmentOffsets)

    /// 読みの全体が一致する語を前に集めた候補の並び
    /// - Parameter isWholeInput: reading が打った読みの全体か
    public func placed(_ candidates: [Candidate], reading: String, isWholeInput: Bool) -> [Candidate] {
        let count = reading.count
        guard limit > 0, count >= DefaultSettings.exactWordMinimumReading, let first = candidates.first,
              let offsets = isWholeInput ? whole : segment else { return candidates }
        let offset = Self.endsWithFunctionWord(first, in: candidates) ? offsets.particle
            : count >= DefaultSettings.exactWordLongReading ? offsets.long : offsets.short
        // 決まった位置に出す候補(登録した語・コマンド)の前には置かない
        guard let base = offset, base > 0 else { return candidates }
        let start = max(base, isWholeInput ? (candidates.lastIndex(where: \.keepsPlace) ?? -1) + 1 : 0)
        guard candidates.count > start else { return candidates }
        let exact = candidates.indices.filter { Self.isExactWord(candidates[$0], reading: reading) }
        let isRare = { (index: Int) in Self.value(candidates[index]) < DefaultSettings.exactWordRareValue }
        let isVerified = { (index: Int) in candidates[index].dictionaryValue.map { $0 < DefaultSettings.exactWordVerifiedValue } ?? false }
        let matches = exact.filter { $0 >= start && isVerified($0) }
            .sorted { (Self.value(candidates[$0]), $1) > (Self.value(candidates[$1]), $0) }
            .prefix(limit)
        guard !matches.isEmpty else { return candidates }
        let target = max(start, (exact.last { !isRare($0) } ?? -1) + 1)
        let moved = Set(matches)
        let rest = { (range: Range<Int>) in range.filter { !moved.contains($0) }.map { candidates[$0] } }
        return rest(0..<target) + matches.map { candidates[$0] } + rest(target..<candidates.count)
    }

    /// 読みの全体が一致する辞書の語 1 つだけでできた候補か．読みのかなそのものは，上の枝や末尾にいつも出るので含めない
    static func isExactWord(_ candidate: Candidate, reading: String) -> Bool {
        candidate.isFromEngine && candidate.readingCount == reading.count && candidate.words.count == 1
            && candidate.words[0].readingCount == reading.count
            && candidate.text != reading && candidate.text != KanaWidth.katakana(from: reading)
    }

    /// 辞書の中での値．文の候補として出た語の score はつながりの点を含み，辞書の語として出た語と比べられないので使わない
    private static func value(_ candidate: Candidate) -> Double { candidate.dictionaryValue ?? -.infinity }

    /// 第 1 候補が助詞か助動詞で終わるか．見えている文から切り出した候補は語の並びを持たないので，同じ字のエンジンの候補の語で見る
    private static func endsWithFunctionWord(_ first: Candidate, in candidates: [Candidate]) -> Bool {
        let words = first.words.isEmpty ? candidates.first { $0.text == first.text && !$0.words.isEmpty }?.words ?? [] : first.words
        guard let last = words.last else { return false }
        return last.endsWithParticle || (words.count > 1 && last.isFunctionWord)
    }
}
