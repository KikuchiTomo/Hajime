import HajimeDomain

/// 日本語の打ち間違いを直す(R-02)．「kyounotenkihayoudesune」→「今日の天気は良いですね」，「koonnichiha」→「こんにちは」．
///
/// 打ったキー全体を Zenzai で見直し，ReadingCorrectionRule で決めた強さで扱う．
/// - 確かなときは直して見せる．直したことは画面に出し，Esc で打ったままに戻せる
/// - 確かでないときは直さず「もしかして」と示すだけにし，Tab で直せるようにする
///
/// 見直すのは，ライブ変換で打鍵が止まったときと，変換を始めるとき．打鍵ごとには見直さない(重いため)．
/// 直したあとに打ったキーは直した読みに続けて入れ，戻すときは打ったままの読みに同じキーを入れ直す
@MainActor
final class ReadingCorrector {
    /// 直した結果
    private struct Applied {
        /// 直す前の読み
        var typed: Composition
        /// 直した読みのキーの数．これより後ろのキーは，直したあとに打ったもの
        var correctedKeyCount: Int
        /// 利用者が「もしかして」から選んだ直しか(Tab)．選んだ直しは，あとの見直しで打ったままに戻さない(戻すのは Esc)
        var accepted = false
    }

    private let converter: any KanaKanjiConverting
    private let settings: any SettingsReading

    private var applied: Applied?
    /// 示しているだけの直した読み
    private(set) var suggestion: Composition?
    /// 利用者が戻した，打ったキー．このキーで始まるあいだは直し直さない
    private var dismissedKeys: String?
    /// 前に見直したキーと結果．同じキーを何度も Zenzai に問い合わせない
    private var lastReview: (keys: String, decision: ReadingCorrectionRule.Decision?)?
    /// 前の見直しで，短い読みなので打ち間違いとしては見直さなかったか．打ち終えたとき(Space)に見直し直す
    private var skippedTypoReview = false
    /// 別のところで求めた訂正の候補(キーの並びごと)．入力を最後まで確定したら捨てる
    private var provided: [String: [ReadingCorrection]] = [:]
    /// 訂正を別のところで求めるか．true なら，求め終わっていないキーは見直さない(入力の処理を待たせない)
    private let usesProvidedCorrections: Bool

    init(converter: any KanaKanjiConverting, settings: any SettingsReading, usesProvidedCorrections: Bool = false) {
        self.converter = converter
        self.settings = settings
        self.usesProvidedCorrections = usesProvidedCorrections
    }

    /// 見直しに要るのに，まだ求めていないキーの並び(打ったままのキー・重なりを 1 回にした並び)．要らなければ nil
    /// final は打ち終えたとき(Space で変換する)．かなになり切っていない末尾のローマ字(「…ましょうak」の k)も見直す
    func pendingKeys(for composition: Composition, final: Bool = false) -> [String]? {
        guard usesProvidedCorrections, let region = reviewableRegion(of: reviewedComposition(from: composition), final: final),
            final || !isShortForTypos(region) else { return nil }
        let all = requiredKeys(for: region)
        let missing = all.filter { provided[$0] == nil }
        return missing.isEmpty ? nil : missing
    }

    /// 別のところで求めた訂正の候補を受け取る
    func provide(_ corrections: [String: [ReadingCorrection]]) {
        provided.merge(corrections) { _, new in new }
        if provided.count > DefaultSettings.maximumProvidedCorrections { provided = corrections }
    }

    /// 見直す部分．読みに英単語(確定させた英単語や Shift で打った英字)があれば，最後の英単語より後ろの日本語だけを見直す．
    /// 英単語は英単語の補正(EnglishWordCorrector)の受け持ちで，日本語の打ち間違いとして直すと「python」が「ぴょん」になる
    private struct Region {
        /// 見直さない前の部分(英単語まで)．直したキーはこれに続けて入れ直す
        var prefix: Composition?
        /// 見直すキー(打ったまま)
        var keys: String
        /// 見直すキーの読み
        var reading: String
    }

    /// 見直せる部分．キーが英小文字と「-」だけで，戻した並びで始まらず，長すぎないもの．
    /// 打っている途中は，かなになり切っていないローマ字が末尾にあれば見直さない(打ちかけの「k」を余分な 1 打として消さない)．
    /// 打ち終えたとき(final)は，それも打ち間違いとして見直す
    private func reviewableRegion(of typed: Composition, final: Bool = false, ignoresDismissal: Bool = false) -> Region? {
        // 記号を含む読みは見直さない
        guard !typed.containsSymbols, let all = typed.rawKeys, let boundary = typed.boundaryAfterEnglish,
            final || typed.isSettled,
            ignoresDismissal || !(dismissedKeys.map(all.hasPrefix) ?? false) else { return nil }
        // 表だけで決めるローマ字の表(RomajiTable.Resolution.tableDriven)では nil になるので，見直さない
        // (訂正は標準の綴りでキーを読むので，標準と違う綴りの表では打ったままの読みと比べられない)
        guard let keys = typed.standardKeys(from: boundary.rawCount) else { return nil }
        // 読みはキーから作る．綴りを直した英単語を見せているとき(gakusri → がくscri)も，日本語として打った読みと比べるため
        let reading = KeyEditSearch.rawReading(of: keys)
        guard !keys.isEmpty, keys.count <= DefaultSettings.maximumKeysForCorrection, keys.allSatisfy(Self.isLetterKey) else { return nil }
        guard boundary.rawCount > 0 else { return Region(prefix: nil, keys: keys, reading: reading) }
        // 英単語の後ろが短いと，打ち間違いと見分けにくく直す意味も薄い
        guard keys.count >= DefaultSettings.minimumKeysForLiveCorrection else { return nil }
        return Region(prefix: typed.truncated(to: boundary), keys: keys, reading: reading)
    }

    /// 見直しに使う訂正を求めるキーの並び(打ったままのキー・重なりを 1 回にした並び・手のずれを戻した並び)
    private func requiredKeys(for region: Region) -> [String] {
        let keys = region.keys
        return [keys] + (settings.current.correction.repeatedKeys ? ReadingCorrectionRule.repeatedKeyVariants(of: keys) : [])
            + handShiftVariants(of: keys)
    }

    /// 手の置き場所がずれたまま打った並びを戻した並び(HandShift．設定でオンのときだけ)．
    /// 打ったキーがローマ字として読み切れるときは試さない．ずれた並びはかなにならない英字が残ることがほとんどで，
    /// 読み切れる並びまで試すと，訂正を求める回数がずれの組の数(6)だけ増えて遅くなるため
    private func handShiftVariants(of keys: String) -> [String] {
        let current = settings.current
        guard current.handShiftCorrection, KeyEditSearch.reading(of: keys) == nil else { return [] }
        return HandShift.variants(of: keys, layout: KeyboardGeometry.of(current.keyboardLayout)).map(\.keys)
    }

    /// 見直さない前の部分(英単語まで)の読み．訂正を別のところで求めるとき，左の文脈に足す
    func unreviewedPrefix(of composition: Composition) -> String? {
        reviewableRegion(of: reviewedComposition(from: composition))?.prefix?.displayReading
    }

    /// 直した読みを見せているか
    var isApplied: Bool { applied != nil }

    /// 今の読みを，直さずに見直し済みにする(訂正が時間内に求まらなかったとき)
    func markReviewed(_ composition: Composition) {
        let typed = reviewedComposition(from: composition)
        lastReview = (typed.rawKeys ?? "", nil)
    }

    /// この読みは見直し済みか(打ったキーが前に見直したときと同じか)
    func isReviewed(_ composition: Composition) -> Bool {
        let typed = reviewedComposition(from: composition)
        return lastReview?.keys == typed.rawKeys
    }

    /// 利用者が選んだ直し(Tab)を見せているか
    private func showsAccepted(_ composition: Composition) -> Bool {
        applied?.accepted == true && typedComposition(from: composition) != nil
    }

    /// 見直す読み．自動で直したものは，打ったままの読みに戻して見直す．
    /// 利用者が選んだ直し(Tab)は，選んだ読みをそのまま見直す(続けて打ったあとや変換するときに，選んだ読みを打ったままに戻さない)
    private func reviewedComposition(from composition: Composition) -> Composition {
        showsAccepted(composition) ? composition : typedComposition(from: composition) ?? composition
    }

    /// 打ったままの読み．直したあとに打ったキーも入れる．直していなければ nil
    func typedComposition(from current: Composition) -> Composition? {
        guard let applied, let keys = current.rawKeys, keys.count >= applied.correctedKeyCount else { return nil }
        let following = keys.dropFirst(applied.correctedKeyCount)
        guard following.allSatisfy(Self.isLetterKey) else { return nil }
        var typed = applied.typed
        for key in following { typed.insertRomaji(key) }
        return typed
    }

    /// 打ったキー全体を見直し，直すなら composition を直した読みにする．
    /// 前に直したものが，続けて打ったキーでもっともらしくなくなったら，打ったままに戻す
    func review(_ composition: inout Composition, makeComposition: () -> Composition, final: Bool = false) {
        // 訂正をまだ求め終わっていなければ，今の表示のまま待つ(直したものを打ったままに戻したりしない)
        if pendingKeys(for: composition, final: final) != nil { return }
        suggestion = nil
        suggestsMisreading = false
        // 利用者が選んだ直し(Tab)は，このあと何を見直しても打ったままに戻さない(戻すのは Esc)
        let accepted = showsAccepted(composition)
        let typed = reviewedComposition(from: composition)
        guard let region = reviewableRegion(of: typed, final: final) else {
            // 打ちかけのローマ字があって見直さなかったときは，見直し済みにしない(打ち終えたときに見直す)
            if final || reviewableRegion(of: typed, final: true) == nil { lastReview = (typed.rawKeys ?? "", nil) }
            // 読み全体が英単語になった入力(donna)も，な行への読み替え(どんな)を示す
            if applied == nil || accepted { suggestNasalRereading(for: typed, final: final, makeComposition: makeComposition) }
            return
        }
        let current = settings.current
        // 誤りの種類ごとのオン・オフと，直さない語(設定)
        let checksTypos = current.typoCorrection == .standard && current.correction.japanese
            && !current.correction.isException(keys: region.keys, reading: region.reading)
        let reviewedKeys = typed.rawKeys ?? ""
        let decision: ReadingCorrectionRule.Decision?
        if let lastReview, lastReview.keys == reviewedKeys, !(final && skippedTypoReview) {
            decision = lastReview.decision
        } else {
            // 短い読みは，打っている途中には打ち間違いとして見直さない(見間違えやすい)．な行への読み替えだけを下で試す
            skippedTypoReview = !final && isShortForTypos(region)
            decision = checksTypos && !skippedTypoReview ? self.decision(for: region).flatMap { isKnownName($0, in: region) ? nil : $0 } : nil
            lastReview = (reviewedKeys, decision)
        }
        if decision == nil, current.misreadings, applied == nil || accepted, let suggested = misreadingSuggestion(for: typed, makeComposition: makeComposition) {
            // よくある読み違い(「ふいんき」)は，打ち間違いではないので直さず，「もしかして」と示すだけにする
            suggestion = suggested
            suggestsMisreading = true
            return
        }
        let base = { region.prefix ?? makeComposition() }
        // 利用者が選んだ直し(Tab)を，選ぶ前の読みには直し戻さない・示し直さない
        let rejectedReading = accepted ? typedComposition(from: composition)?.conversionReading : nil
        // 「nn」のあとの母音を な行に読み替えた読みのほうが，訂正の読みよりもっともらしいときは，訂正を使わずに読み替えを示す
        // (gomennasai を「ごめんさい」に直さず，「ごめんなさい」を示す)
        let chosen = prefersNasalRereading(over: decision, in: region) ? nil : decision
        // 打ち間違いを直すものが無く(示すだけの訂正は除く)，1 つだけの n を「ん」に読み替えた読みのほうがはっきりもっともらしいときは，
        // その読みを 1 番目にする
        var directlyCorrects = false
        if case .apply = chosen { directlyCorrects = true }
        if !directlyCorrects, !accepted, suggestion == nil, let adopted = singleNasalAdoption(for: typed, final: final, prepareForConversion: nil, makeComposition: makeComposition) {
            applied = Applied(typed: typed, correctedKeyCount: adopted.rawKeys?.count ?? 0)
            composition = adopted
            return
        }
        switch chosen {
        // 綴りを直して確定させた英単語があるときは，それより大きく変える日本語の直しで英単語を消さない(jvascriptdekaku を 以下せっかく にしない)
        case .apply(let correction) where typed.correctedWordKeyEdits.map { winsOverEnglish(correction, in: region, englishKeyEdits: $0) } ?? true:
            guard let corrected = compose(correction.keys, onto: base),
                corrected.conversionReading != typed.conversionReading, corrected.conversionReading != rejectedReading else {
                if !accepted {
                    if applied != nil { composition = typed }
                    applied = nil
                }
                return
            }
            applied = Applied(typed: typed, correctedKeyCount: corrected.rawKeys?.count ?? 0)
            composition = corrected
        case .suggest(let correction):
            if !accepted {
                if applied != nil { composition = typed }
                applied = nil
            }
            suggestion = compose(correction.keys, onto: base)
            if suggestion?.conversionReading == rejectedReading { suggestion = nil }
        case .apply, nil:
            if !accepted {
                if applied != nil { composition = typed }
                applied = nil
            }
        }
        // 打ち間違いとして直すものも示すものも無いときは，「nn」のあとの母音を な行に読み替えた読みを示す(konnichiha → こんにちは)．
        // 言語モデルを使わずに求めるので，Zenzai が無くても出る．自動では直さない(「nn」は必ず「ん」)
        if chosen == nil, suggestion == nil, applied == nil || accepted {
            suggestNasalRereading(for: typed, final: final, makeComposition: makeComposition)
        }
    }

    /// 打ち間違いの訂正(decision)より，な行への読み替えを示すほうがよいか．読み替えが「もしかして」の境目に届き，
    /// 読み替えた読みの変換のもっともらしさが，訂正の読みより高いときだけ．「もしかして」を出さない設定では訂正のままにする
    private func prefersNasalRereading(over decision: ReadingCorrectionRule.Decision?, in region: Region) -> Bool {
        guard let correction = decision?.correction, settings.current.showsSuggestions, let reread = nasalRereading(keys: region.keys),
            reread.isWorthSuggesting, correction.keys != reread.keys else { return false }
        return converter.plausibility(of: reread.reading) > converter.plausibility(of: KanaWidth.hiragana(from: correction.reading))
    }

    /// 1 つだけの n を「ん」に読み替えた読みのほうがはっきりもっともらしければ，その読みにする(konya → こんや)．
    /// ライブ変換で打鍵が止まったとき・Enter・Space のどれでも同じ読みになるよう，見直しとは別に呼べる．
    /// 打ち間違いを直したあと・直した読みを選んだあと・示している読みがあるときは何もしない．Esc で打ったままに戻せる
    @discardableResult
    func adoptSingleNasal(_ composition: inout Composition, final: Bool, prepareForConversion: ((String) -> Void)? = nil, makeComposition: () -> Composition) -> Bool {
        guard applied == nil, suggestion == nil else { return false }
        guard let adopted = singleNasalAdoption(for: composition, final: final, prepareForConversion: prepareForConversion,
                                                makeComposition: makeComposition) else { return false }
        applied = Applied(typed: composition, correctedKeyCount: adopted.rawKeys?.count ?? 0)
        composition = adopted
        return true
    }

    /// 1 つだけの n を「ん」に読み替えた読みにした組み立て．読み替えない(境目に届かない・設定で補正を使わない・打ったとおりの読みで済んでいる)ときは nil
    private func singleNasalAdoption(for typed: Composition, final: Bool, prepareForConversion: ((String) -> Void)?, makeComposition: () -> Composition) -> Composition? {
        let current = settings.current
        guard current.typoCorrection == .standard, current.correction.japanese,
            let region = reviewableRegion(of: typed, final: final),
            !current.correction.isException(keys: region.keys, reading: region.reading),
            let reread = singleNasalReading(keys: region.keys),
            let adopted = compose(reread.keys, onto: { region.prefix ?? makeComposition() }),
            adopted.conversionReading != typed.conversionReading else { return nil }
        let syllables = Self.nyKana(typedKeys: region.keys, editedKeys: reread.keys)
        let editedReading = KeyEditSearch.rawReading(of: reread.keys)
        guard !syllables.isEmpty,
            !typedReadingIsResolved(syllables: syllables, reading: region.reading, editedReading: editedReading, prepareForConversion: prepareForConversion)
        else { return nil }
        return adopted
    }

    /// 読み替えたところ(n を足した位置)の，打ったとおりの読みでの「にゃ」「にゅ」「にょ」の位置(かなの何字目か)とそのかな
    private static func nyKana(typedKeys: String, editedKeys: String) -> [(index: Int, kana: String)] {
        let typed = Array(typedKeys), edited = Array(editedKeys)
        var result: [(Int, String)] = []
        var i = 0, j = 0
        while i < typed.count, j < edited.count {
            if typed[i] == edited[j] {
                i += 1
                j += 1
            } else {
                // 足した n．i は y の位置で，その前の n から「にゃ」が始まる
                guard i >= 1, typed[i] == "y" else { return [] }
                let index = KeyEditSearch.rawReading(of: String(typed.prefix(i - 1))).count
                let kana = Array(KeyEditSearch.rawReading(of: String(typed.prefix(i + 2))))
                guard kana.count >= index + 2 else { return [] }
                result.append((index, String(kana[index..<(index + 2)])))
                j += 1
            }
        }
        return result
    }

    /// 打ったとおりの読みが，「にゃ」などのかなを残さずに漢字の語になっているか(たにょうしょう → 多尿症)．
    /// 打ったとおりの読み全体の変換の上位 DefaultSettings.nasalAdoptionCheckedCandidates 個に，漢字を含み，「にゃ」などのかなを含まない候補があるか見る．
    /// その候補が読み替えた読みの上位にも出るとき(ほにゃくする，ほんやくする → 翻訳する)は，読み替えた読みの変換でもあるので数えない．
    /// Space で変換するとき(prepareForConversion あり)は，数えずに見る．AI が自分で読み直した結果(ぱにゃ → パン屋)が使われるため
    private func typedReadingIsResolved(syllables: [(index: Int, kana: String)], reading: String, editedReading: String, prepareForConversion: ((String) -> Void)?) -> Bool {
        // Space で変換するときは，別のモデルの結果も使って見る(AI が自分で読み直す，ぱにゃ → パン屋)
        prepareForConversion?(reading)
        func top(_ reading: String) -> [String] {
            converter.candidates(for: reading).filter { $0.readingCount == reading.count }
                .prefix(DefaultSettings.nasalAdoptionCheckedCandidates).map(\.text)
        }
        let resolved = top(reading).filter { text in
            text.contains(where: Self.isIdeograph)
                && syllables.allSatisfy { !text.contains($0.kana) && !text.contains(KanaWidth.katakana(from: $0.kana)) }
        }
        if resolved.isEmpty { return false }
        if prepareForConversion != nil { return true }
        let edited = top(editedReading)
        return resolved.contains { !edited.contains($0) }
    }

    private static func isIdeograph(_ character: Character) -> Bool {
        character.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
    }

    /// な行に読み替えた読みが「もしかして」の境目に届けば，示す
    private func suggestNasalRereading(for typed: Composition, final: Bool, makeComposition: () -> Composition) {
        guard settings.current.showsSuggestions,
            let target = nasalTarget(for: typed, final: final, ignoresDismissal: false),
            target.reread.isWorthSuggesting else { return }
        suggestion = compose(target.reread.keys, onto: { target.prefix ?? makeComposition() })
    }

    /// Space の候補に入れる，「nn」のあとの母音を な行に読み替えた読み．無ければ nil．
    /// 「もしかして」を出さない設定でも，Esc で取り下げたあとでも入れる(候補の一覧は利用者が開くもので，1 番目は変わらない)．
    /// 打ち間違いを直して見せているときは入れない
    func nasalAlternative(for composition: Composition, makeComposition: () -> Composition) -> Composition? {
        guard applied == nil, let target = nasalTarget(for: composition, final: true, ignoresDismissal: true) else { return nil }
        return compose(target.reread.keys, onto: { target.prefix ?? makeComposition() })
    }

    /// な行への読み替えと，その前に残す部分(英単語まで)．読み替えるものが無いか，打ち間違いの補正を使わない設定なら nil．
    /// 見直す部分(英単語より後ろ)に無ければ，英単語として確定させた語の中の「nn」(donna → どんな)を読み替える
    private func nasalTarget(for typed: Composition, final: Bool, ignoresDismissal: Bool) -> (prefix: Composition?, reread: NasalRereading.Result)? {
        let current = settings.current
        guard current.typoCorrection == .standard, current.correction.japanese else { return nil }
        if let region = reviewableRegion(of: typed, final: final, ignoresDismissal: ignoresDismissal),
            !current.correction.isException(keys: region.keys, reading: region.reading),
            let reread = nasalRereading(keys: region.keys) {
            return (region.prefix, reread)
        }
        // 英単語として確定させた語の中．綴りを直した英単語(打ったキーと語が対応しない)は除く．読みは打ったキー全体をローマ字として読み直す
        let words = typed.frozenWordKeyRanges
        guard !words.isEmpty, typed.correctedWordKeyEdits == nil, final || typed.isSettled, let all = typed.rawKeys,
            ignoresDismissal || !(dismissedKeys.map(all.hasPrefix) ?? false),
            let keys = typed.standardKeys(from: 0), keys.count <= DefaultSettings.maximumKeysForCorrection, keys.allSatisfy(Self.isLetterKey),
            !current.correction.isException(keys: keys, reading: KeyEditSearch.rawReading(of: keys)),
            let reread = nasalRereading(keys: keys, isAllowed: { position in words.contains { $0.contains(position) && $0.contains(position - 2) } })
        else { return nil }
        return (nil, reread)
    }

    /// 打っている途中には打ち間違いとして見直さない短い読みか
    private func isShortForTypos(_ region: Region) -> Bool {
        region.keys.count < DefaultSettings.minimumKeysForLiveCorrection
    }

    /// 1 つだけの n の読み替えで 1 番目の読みにするもの(キーの並びごと)
    private var singleNasalReadings: [String: NasalRereading.Result?] = [:]

    /// 1 つだけの n のあとの y(nya・nyu・nyo)を「ん」+や行に読み替えた読みで，1 番目の読みにする境目(DefaultSettings.singleNasalAdoptionGain)に届くもの．
    /// n のあとの母音(na・ni・nu・ne・no)は な行なので読み替えない．「nn」のあとも読み替えない(「nn」は必ず「ん」)
    private func singleNasalReading(keys: String) -> NasalRereading.Result? {
        if let known = singleNasalReadings[keys] { return known }
        guard keys.count >= DefaultSettings.minimumKeysForNasalRereading, NasalRereading.isPossible(in: keys) else { return nil }
        var result = NasalRereading.reread(keys: keys, minimumGain: DefaultSettings.singleNasalAdoptionGain,
                                           isAllowed: { NasalRereading.isSingleNasalBeforeY(position: $0, in: keys) },
                                           plausibility: converter.plausibility(of:))
        if result?.addsSingleNasal != true { result = nil }
        if singleNasalReadings.count >= DefaultSettings.maximumRememberedNasalRereadings { singleNasalReadings = [:] }
        singleNasalReadings[keys] = result
        return result
    }

    /// 前に求めた な行への読み替え(キーの並びごと)．同じキーで何度も変換しない．入力を最後まで確定したら捨てる
    private var nasalRereadings: [String: NasalRereading.Result?] = [:]

    /// 「nn」のあとの母音・y を な行に読み替えた読み(NasalRereading)．Space の候補に入れる境目に届かなければ nil．
    /// isAllowed は英単語の中だけを試すときの絞り込み(キーの並びが同じなら絞り込みも同じ)
    private func nasalRereading(keys: String, isAllowed: ((Int) -> Bool)? = nil) -> NasalRereading.Result? {
        let cacheKey = (isAllowed == nil ? "" : "@") + keys
        if let known = nasalRereadings[cacheKey] { return known }
        guard keys.count >= DefaultSettings.minimumKeysForNasalRereading, NasalRereading.isPossible(in: keys) else { return nil }
        let result = NasalRereading.reread(keys: keys, minimumGain: DefaultSettings.nasalRereadingCandidateGain,
                                           isAllowed: isAllowed ?? { _ in true }, plausibility: converter.plausibility(of:))
        if nasalRereadings.count >= DefaultSettings.maximumRememberedNasalRereadings { nasalRereadings = [:] }
        nasalRereadings[cacheKey] = result
        return result
    }

    /// 綴りを直した英単語と取り合ったときに，日本語の直しにするか．英単語の直しよりキーを変える数が少なければ日本語にする．
    /// 同じ数なら，日本語の直しを変換してカタカナの語(外来語)が出るときは英単語を残す(pyhton を ピュトン にしない)
    private func winsOverEnglish(_ correction: ReadingCorrection, in region: Region, englishKeyEdits: Int) -> Bool {
        let edits = Self.keyEdits(of: correction, in: region)
        guard edits == englishKeyEdits else { return edits < englishKeyEdits }
        let reading = KanaWidth.hiragana(from: correction.reading)
        let text = converter.candidates(for: reading).first { $0.readingCount == reading.count }?.text ?? reading
        return !text.contains(where: KanaWidth.isKatakana)
    }

    /// 直しで変えたキーの数
    private static func keyEdits(of correction: ReadingCorrection, in region: Region) -> Int {
        EditDistance.damerauLevenshtein(region.keys, correction.keys)
    }

    /// 示していた直した読みにする(Tab)．直したら true．
    /// 読み違いを直したときは，打ったキーと読みが対応しなくなるので，Esc で戻せる直しにはしない(Backspace で消せる)
    func acceptSuggestion(_ composition: inout Composition) -> Bool {
        guard let suggested = suggestion else { return false }
        if suggestsMisreading {
            composition = suggested
            suggestion = nil
            suggestsMisreading = false
            applied = nil
            return true
        }
        applied = Applied(typed: composition, correctedKeyCount: suggested.rawKeys?.count ?? 0, accepted: true)
        composition = suggested
        suggestion = nil
        return true
    }

    /// 示していた読みを出さないようにする．利用者が取り下げたのではないので，次に見直したときはまた示せる
    func withdrawSuggestion() {
        suggestion = nil
    }

    /// 示していた読みを取り下げる(Esc)．このキーで始まるあいだは示し直さない．取り下げたら true
    func dismissSuggestion(for composition: Composition) -> Bool {
        guard suggestion != nil else { return false }
        suggestion = nil
        dismissedKeys = composition.rawKeys
        return true
    }

    /// 打ったままの読みに戻す(Esc)．戻したら true
    func revert(_ composition: inout Composition) -> Bool {
        guard let typed = typedComposition(from: composition) else {
            applied = nil
            return false
        }
        dismissedKeys = typed.rawKeys
        rejectedPhrase = changedClause(typed: typed.conversionReading, corrected: composition.conversionReading)
        composition = typed
        applied = nil
        suggestion = nil
        return true
    }

    /// この入力で最後に戻した補正で直されていた語句(打ったままの読みの，直された部分を含む文節)．戻した補正を覚えるのに使う
    private(set) var rejectedPhrase: String?

    /// 打ったままの読みのうち，直されて違っていた部分を含む文節．
    /// 文節に分けられないときや，文節が DefaultSettings.minimumRememberedPhraseLength に満たないときは読み全体にする．
    /// 短い語句(「う」)を覚えると，その字を含むほかの文まで直さなくなるため
    private func changedClause(typed: String, corrected: String) -> String? {
        guard let clause = changedSpan(typed: typed, corrected: corrected), clause.count >= DefaultSettings.minimumRememberedPhraseLength else {
            return typed.isEmpty ? nil : typed
        }
        return clause
    }

    private func changedSpan(typed: String, corrected: String) -> String? {
        let a = Array(typed), b = Array(corrected)
        let prefix = zip(a, b).prefix { $0 == $1 }.count
        let suffix = min(zip(a.reversed(), b.reversed()).prefix { $0 == $1 }.count, min(a.count, b.count) - prefix)
        let end = max(a.count - suffix, min(prefix + 1, a.count))
        guard prefix < end else { return nil }
        let clauses = ClauseSplitter.clauses(of: converter.segmentationWords(for: typed), reading: typed)
        guard clauses.reduce(0, { $0 + $1.readingCount }) == a.count else { return nil }
        var start = 0, from = 0, to = a.count
        var foundStart = false
        for clause in clauses {
            let clauseEnd = start + clause.readingCount
            if !foundStart, clauseEnd > prefix {
                from = start
                foundStart = true
            }
            if clauseEnd >= end {
                to = clauseEnd
                break
            }
            start = clauseEnd
        }
        return String(a[from..<to])
    }

    /// 読みを編集した(Backspace)．直した部分まで消したら，直した読みのまま受け入れたことにする
    func didEdit(_ composition: Composition) {
        suggestion = nil
        if let applied, (composition.rawKeys?.count ?? 0) < applied.correctedKeyCount {
            self.applied = nil
        }
        if let dismissed = dismissedKeys, let keys = composition.rawKeys, !keys.hasPrefix(dismissed) {
            dismissedKeys = nil
        }
    }

    /// 打ち続けた．示していた読みは古くなるので消す．英小文字と「-」のほかのキー(「'」や「z.」の「.」)を打ったら，
    /// 打ったままの読みを組み立て直せないので，直したものをそのまま受け入れたことにする
    func didType(_ key: Character) {
        suggestion = nil
        if !Self.isLetterKey(key) { applied = nil }
    }

    /// 英字のまま確定した数字や記号を足した．直したものはそのまま受け入れたことにする
    func didInsertLiteral() {
        applied = nil
        suggestion = nil
    }

    /// 読みの組み立てが変わった(英単語を確定させた)．打ったキーが同じでも見直し直す
    func forgetReview() {
        lastReview = nil
    }

    func reset() {
        applied = nil
        suggestion = nil
        dismissedKeys = nil
        rejectedPhrase = nil
        lastReview = nil
        nasalRereadings = [:]
        singleNasalReadings = [:]
        skippedTypoReview = false
        provided = [:]
    }

    // MARK: - 内部

    /// 示している読みが，よくある読み違いを直したものか
    private var suggestsMisreading = false

    /// 読みの末尾がよくある読み違いなら，正しい読みにした読み(Misreadings)
    private func misreadingSuggestion(for typed: Composition, makeComposition: () -> Composition) -> Composition? {
        let reading = typed.conversionReading
        guard let match = Misreadings.suffixEntry(in: reading), match.entry.correctReading != match.entry.reading else { return nil }
        var suggested = makeComposition()
        suggested.insertKana(String(reading.prefix(match.start)) + match.entry.correctReading)
        return suggested
    }

    /// 直そうとする所が，辞書にある長い名前(人名や作品名)の読みの中に収まっているか．収まっていれば，打ったとおりで合っているとみなし，直しも示しもしない．
    /// 訂正を求める変換器は同梱の辞書を持たず(ZenzaiTypoService)，辞書にある名前も知らない語として点を付けるので，表示の変換と同じ辞書で確かめる．
    /// 語の区切りを求めるのは，直すか示すものがあったときだけ
    private func isKnownName(_ decision: ReadingCorrectionRule.Decision, in region: Region) -> Bool {
        // 読みの全体が 1 語と一致するときは，語の区切りで別の語に分かれていても，打ったとおりとみなす
        KnownWordReading.isName(region.reading, in: converter.candidates(for: region.reading))
            || KnownWordReading.explains(converter.segmentationWords(for: region.reading), typed: region.reading,
                                         corrected: KanaWidth.hiragana(from: decision.correction.reading))
    }

    private func decision(for region: Region) -> ReadingCorrectionRule.Decision? {
        let keys = region.keys
        // 別のところで求めるときは，求め終わっていなければ見直さない(入力の処理を待たせない)
        func corrections(_ keys: String) -> [ReadingCorrection]? {
            if let found = provided[keys] { return found }
            return usesProvidedCorrections ? nil : converter.typoCorrections(forKeys: keys)
        }
        guard var candidates = corrections(keys) else { return nil }
        // 文の末尾で同じキーを続けて 2 回打った誤りは Zenzai の訂正では探さないので，1 回にした並びも見直して比べる．
        // 直すと決まったあとも試す．試さないと，重なりを 1 回にした文よりもっともらしくない文に直すことがある(評価で 1 件 → 4 件)
        for variant in settings.current.correction.repeatedKeys ? ReadingCorrectionRule.repeatedKeyVariants(of: keys) : [] {
            guard let found = corrections(variant) else { return nil }
            candidates += found.map { $0.adding(cost: DefaultSettings.repeatedKeyCost) }
        }
        // 手のずれを戻した並び．戻した並びにさらに残る打ち間違いも Zenzai が直すので，その候補もずれの手間を足して比べる
        for variant in handShiftVariants(of: keys) {
            guard let found = corrections(variant) else { return nil }
            candidates += found.map { $0.adding(cost: DefaultSettings.handShiftCost) }
        }
        candidates.sort { $0.score > $1.score }
        let rule = ReadingCorrectionRule(level: settings.current.typoCorrection, sensitivity: settings.current.correctionSensitivity,
                                         suggests: settings.current.showsSuggestions)
        // キーの打ち間違いで直すか示すものがあればそれにする．無いときだけ，かなの単位の候補(言い違い・書き違い)も入れて決める
        if let decision = rule.decision(among: candidates.filter { !$0.isReadingEdit }, reading: region.reading, typedKeys: keys) { return decision }
        guard candidates.contains(where: \.isReadingEdit) else { return nil }
        return rule.decision(among: candidates, reading: region.reading, typedKeys: keys)
    }

    /// 打ったときと同じ順にキーを入れ直す．base は入れ直す前の読み(英単語までの部分か，空の読み)
    private func compose(_ keys: String, onto base: () -> Composition) -> Composition? {
        var composition = base()
        for key in keys { composition.insertRomaji(key) }
        return composition.isEmpty ? nil : composition
    }

    /// 見直しと組み立て直しに使えるキー(英小文字と長音の「-」)
    private static func isLetterKey(_ key: Character) -> Bool {
        (key.isASCII && key.isLetter && key.isLowercase) || key == "-"
    }
}
