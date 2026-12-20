import HajimeDomain

/// 候補ウィンドウ(一覧と文節格子)に出す内容を，入力の状態から組み立てる．
/// 状態を持たない計算だけなので，InputSession から分けておく
enum PanelBuilder {
    static let asTypedNote = "入力のまま"
    static let correctedNote = CandidatePanel.correctedAnnotation
    static let englishInputNote = Note.info("Tab 日本語に変換")
    /// 英字入力で日本語にして見せているときの案内
    static let englishInputJapaneseNote = Note.info("Esc 英字に戻す　Tab 変換")
    /// 選んでいる候補を学習から消したときの案内
    static let candidateForgottenNote = Note.info("学習から削除しました")
    /// 最後に確定した語の学習を取り消したときの案内
    static let lastCommitForgottenNote = Note.info("直前の学習を取り消しました")
    /// 確定を取り消して，確定する前の変換に戻したときの案内
    static let commitUndoneNote = Note.info("確定を取り消しました")
    /// 戻した補正を覚えたときの案内．phrase は覚えた語句(打ったままの読み)
    static func correctionRememberedNote(_ phrase: String) -> Note { .info("「\(phrase)」は今後修正しません") }
    /// 文脈学習が初めて効いたときの 1 回だけの案内．学習がオンであることと，止め方(入力メニュー)・消し方(キーまたは設定の「学習」)を伝える．
    /// forgetKey は「学習から消す」キーの名前．割り当てが無ければキーの部分を出さない
    static func learningFirstUseNote(forgetKey: String?) -> Note {
        Note(tone: .info, title: "前に選んだ候補を先に出しました．止めるのは入力メニューの「学習を一時停止」", key: forgetKey, keyAction: forgetKey.map { _ in "学習から消す" })
    }
    /// 同じ種類の書き方に直すことが続いたときの，設定の変更の提案(文脈学習の段 3)．自動では変えず，設定の場所だけを伝える．直した語は含めない
    static func styleProposalNote(_ proposal: CorrectionStyleProposal) -> Note {
        switch proposal {
        case .okuriganaAllowed: .info("送り仮名を「行なう」の形にそろえる設定があります．設定の「送り仮名」で変えられます")
        case .okuriganaStandard: .info("送り仮名を「行う」の形にそろえる設定があります．設定の「送り仮名」で変えられます")
        case .numberFullwidth: .info("数字を全角にそろえる設定があります．設定の「数字幅」で変えられます")
        case .numberHalfwidth: .info("数字を半角にそろえる設定があります．設定の「数字幅」で変えられます")
        }
    }
    /// 予測に表示しない語句に入れたときの案内．text は入れた語句
    static func predictionHiddenNote(_ text: String) -> Note { .info("「\(text)」は今後予測に表示しません") }

    /// 連想変換で，選んでいる語の連想が見つからなかったときの案内(R-18)
    static let noAssociationNote = Note.info("連想候補なし")
    /// 連想変換を使う設定で，引ける連想の辞書が無いときの案内
    static let noAssociationDictionaryNote = Note.info("連想辞書なし")

    /// 打ち間違いの案内の主な語と，キーでできること
    private static let correctedTitle = "修正"
    private static let suggestionTitle = "もしかして"
    private static let revertAction = "元に戻す"
    private static let applyAction = "修正"
    private static let selectAction = "選択"
    private static let replaceAction = "入れ替え"
    private static let nextPlaceAction = "次へ"

    // 案内に出すキーは，キー設定の表でそのコマンドに割り当てた最初のキー(R-17)．キーが無ければキーの部分を出さない

    /// 英単語を直した候補が先頭の一覧の案内．key は次の候補のキー
    static func correctionNote(key: String?) -> Note {
        Note(tone: .correction, title: correctedTitle, key: key, keyAction: key.map { _ in revertAction })
    }

    /// 打っているあいだの候補のウィンドウの案内．keys は候補を選び始めるキー(無いものは除いてある)．
    /// キーは文字で書かず，描く側でキーごとのキーキャップにする
    static func suggestionNote(keys: [String]) -> Note? {
        keys.isEmpty ? nil : Note(tone: .info, title: "", key: keys.joined(separator: IndicatorLabels.keySeparator), keyAction: selectAction)
    }

    /// 読み直しで変換が分かれた所に添える，別の候補のウィンドウ．入れ替える前は別の表記だけを，入れ替えたあとは元の表記も並べる．
    /// 番号キーは読みに数字を打つキーなので番号を振らない．index と total は何か所目か(2 か所以上あるときだけ足元に「1/2」と出す)，acceptKey は表記を入れ替えるキー，
    /// nextKey は次の所へ移るキー(次の所があるときだけ案内に出す)
    static func rereadingPanel(_ tag: RereadingState.Tag, anchor: Int?, index: Int, total: Int, acceptKey: String?, nextKey: String? = nil) -> CandidatePanel {
        let entries = tag.entries
        var panel = CandidatePanel(
            variants: [], selectedVariant: nil,
            entries: entries.map { CandidatePanel.Entry(text: tag.differingText($0), annotation: nil) },
            selectedEntry: tag.choice == 0 ? nil : entries.firstIndex(of: tag.choice), focus: .candidate, position: total > 1 ? index + 1 : 0, total: total,
            note: acceptKey.map { key in
                let next = index + 1 < total ? nextKey.map { "\($0) \(nextPlaceAction)" } : nil
                return Note(tone: .info, title: next ?? "", key: key, keyAction: replaceAction)
            }
        )
        panel.showsNumbers = false
        panel.anchor = anchor
        return panel
    }

    /// 分岐図か一覧で，打ち間違いを直したときの案内．key は取り消しのキー
    /// 文節をその場で打ち直しているときの案内．subject は打ち直す前の文節，key は打ち直した読みを変換するキー
    static func inlineEditNote(replacing subject: String, key: String?) -> Note {
        Note(tone: .info, title: "再入力", subject: subject, key: key, keyAction: key.map { _ in "変換" })
    }

    static func readingCorrectionNote(key: String?) -> Note {
        Note(tone: .correction, title: correctedTitle, key: key, keyAction: key.map { _ in revertAction })
    }

    /// ライブ変換で打ち間違いを直したときの案内．typed は直す前の文，key は取り消しのキー
    static func readingCorrectedNote(typed: String, key: String?) -> Note {
        Note(tone: .correction, title: correctedTitle, subject: typed, key: key, keyAction: key.map { _ in revertAction })
    }

    /// 直さずに示すときの案内．corrected は直した文，key は「もしかして」に直すキー
    static func readingSuggestionNote(_ corrected: String, key: String?) -> Note {
        Note(tone: .suggestion, title: suggestionTitle, subject: corrected, key: key, keyAction: key.map { _ in applyAction })
    }

    /// 打ち間違いを直した部分を含む文節か．直した読みの部分(changed．読みの先頭からの文字数)にかかる文節で，
    /// 打ったままの候補を選んでいないもの．「もしかして」の直した候補を選んだ文節も含む
    static func isCorrected(_ segment: SegmentLattice.Segment, changed: Range<Int>?) -> Bool {
        switch segment.selected.origin {
        case .correction: return true
        // 打ったままと，連想で選び直した単語は，打ち間違いを直したものではない
        case .asTyped, .association, .command, .romajiReading: return false
        case .engine, .variant, .sentencePart, .combined, .symbol, .emoji, .userDictionary:
            guard let changed else { return false }
            return (segment.readingStart..<(segment.readingStart + segment.readingLength)).overlaps(changed)
        }
    }

    /// - Parameters:
    ///   - nextKey: 次の候補のキーの名前(英単語を直した候補の案内に出す)
    ///   - corrected: 打ち間違いを直した読みの部分(読みの先頭からの文字数)．候補の中の当たる語句に補正の下線を引く
    ///   - detail: 候補の文字のあとに控えめに添える説明(絵文字の名前)．無ければ nil
    static func listPanel(for selection: CandidateSelection, composition: Composition, showsVariants: Bool,
                          perPage: Int = DefaultSettings.candidatesPerPage, nextKey: String? = nil, corrected: Range<Int>? = nil,
                          detail: (Candidate) -> String? = { _ in nil }) -> CandidatePanel {
        let variants = showsVariants
            ? ScriptVariant.allCases.map { CandidatePanel.Variant(label: $0.label, isAvailable: $0.apply(to: composition) != nil) }
            : []
        let focusedIndex: Int
        let selectedVariant: Int?
        switch selection.focus {
        case .candidate(let index):
            focusedIndex = index
            selectedVariant = nil
        case .variant(let variant):
            focusedIndex = 0
            selectedVariant = ScriptVariant.allCases.firstIndex(of: variant)
        }
        let pageStart = focusedIndex / perPage * perPage
        let pageEnd = min(pageStart + perPage, selection.candidates.count)
        let reading = composition.conversionReading
        let entries = (pageStart..<pageEnd).map { index in
            if let entry = commandEntry(selection.candidates[index]) { return entry }
            let candidate = selection.candidates[index]
            let range = corrected.flatMap { CorrectedSpan.textRange(of: CorrectedSpan.pieces(of: candidate, reading: reading, changed: $0)) }
            // 前の文節(shownPrefix)は一覧に出さない
            let text = !selection.shownPrefix.isEmpty && candidate.text.hasPrefix(selection.shownPrefix)
                ? String(candidate.text.dropFirst(selection.shownPrefix.count)) : candidate.text
            let annotation = selection.annotations[index]
            return CandidatePanel.Entry(text: text, annotation: annotation ?? candidate.comment.map(commentTag),
                                        corrected: selection.shownPrefix.isEmpty ? range : nil, hasComment: annotation == nil && candidate.comment != nil,
                                        detail: detail(candidate))
        }
        let isCorrected = selection.candidates.first?.origin == .correction
        return CandidatePanel(
            variants: variants,
            selectedVariant: selectedVariant,
            entries: entries,
            selectedEntry: selectedVariant == nil ? focusedIndex - pageStart : nil,
            focus: selectedVariant == nil ? .candidate : .variants,
            position: focusedIndex + 1,
            total: selection.candidates.count,
            note: isCorrected ? correctionNote(key: nextKey) : nil
        )
    }

    /// 候補のウィンドウのタグに出すコメント．長いコメント(住所など)は先頭だけを出し，押したときはすべてを入れる
    static func commentTag(_ comment: String) -> String {
        comment.count <= DefaultSettings.userDictionaryCommentShownLength ? comment : String(comment.prefix(DefaultSettings.userDictionaryCommentShownLength)) + "…"
    }

    /// タグにコメントを出す候補か．打ったまま・直した候補・コマンドのタグはコメントより先に出す
    static func hasComment(_ candidate: Candidate) -> Bool {
        switch candidate.origin {
        case .asTyped, .correction, .command: false
        default: candidate.comment != nil
        }
    }

    /// コマンドの候補の行．印(▶)の代わりに種類と「コマンド」のタグを付け，文字を入れる候補と見分けられるようにする．コマンドでなければ nil
    static func commandEntry(_ candidate: Candidate) -> CandidatePanel.Entry? {
        guard let kind = candidate.commandKind else { return nil }
        return CandidatePanel.Entry(text: LauncherCommand.title(ofCandidateText: candidate.text), annotation: CandidatePanel.commandAnnotation, command: kind)
    }

    /// コマンドの候補を選んでいるときの案内(確定のキーで動く)．key は確定のキー．キーが無ければ nil
    static func commandNote(key: String?) -> Note? {
        key.map { Note(tone: .info, title: "", key: $0, keyAction: "実行") }
    }

    /// 選んでいる候補に連想があるときの知らせ．key は連想変換のキー
    static func associationHint(key: String?) -> AssociationHint { AssociationHint(key: key, label: "連想") }

    // MARK: 連想(R-18)

    /// 連想の見出し
    static func associationHeading(_ list: AssociationList) -> AssociationHeading {
        AssociationHeading(headword: list.associations.headword, label: list.group.label, group: list.groupIndex + 1,
                           groupCount: list.associations.groups.count)
    }

    /// 一覧で出す連想．1 ページにはひとつの意味のまとまりの語だけを並べ，位置はまとまりの中で数える
    static func associationListPanel(for list: AssociationList, perPage: Int) -> CandidatePanel {
        let page = list.page(perPage: perPage)
        var panel = CandidatePanel(
            variants: [],
            selectedVariant: nil,
            entries: page.words.map { CandidatePanel.Entry(text: $0, annotation: nil) },
            selectedEntry: page.selected,
            focus: .candidate,
            position: list.indexInGroup + 1,
            total: list.group.words.count,
            note: nil
        )
        panel.association = associationHeading(list)
        return panel
    }

    /// 分岐図で出す連想．lattice は選んでいる連想の語を注目している文節に入れたもの．
    /// 注目している文節の下の枝に今のまとまりの語を並べ，上の枝(字種)は出さない
    static func associationLatticePanel(for lattice: SegmentLattice, list: AssociationList, perPage: Int) -> LatticePanel {
        var panel = latticePanel(for: lattice, perPage: perPage, showsVariants: false)
        let page = list.page(perPage: perPage)
        if let focused = panel.columns.firstIndex(where: \.isFocused) {
            panel.columns[focused].alternatives = page.words
            panel.columns[focused].selectedAlternative = page.selected
            panel.columns[focused].alternativeNotes = []
            panel.columns[focused].alternativeCommands = []
            panel.columns[focused].alternativeDetails = []
            panel.columns[focused].isUncertain = false
        }
        panel.position = list.indexInGroup - page.selected + 1
        panel.total = list.group.words.count
        panel.association = associationHeading(list)
        return panel
    }

    /// showsVariants が false なら上の枝(字種)を出さない(設定の「候補の上に文字種の行を表示」)
    /// corrected は打ち間違いを直した読みの部分．かかる文節に補正の印を付ける(isCorrected)
    /// recalled は注目している文節の第 1 候補を，直した変換の記録から出しているか(文脈学習．R-33)
    /// recalledDetail は recalled のとき，第 1 候補に添える理由(回数と日数．CandidatePanel.recalledDetail)
    /// detail は候補の文字のあとに控えめに添える説明(絵文字の名前)
    static func latticePanel(for lattice: SegmentLattice, perPage perSegment: Int = DefaultSettings.latticeCandidatesPerSegment,
                             showsVariants: Bool = true, corrected: Range<Int>? = nil, recalled: Bool = false, recalledDetail: String? = nil,
                             detail: (Candidate) -> String? = { _ in nil }) -> LatticePanel {
        var position = 1
        var total = 0
        let columns = lattice.segments.enumerated().map { index, segment -> LatticePanel.Column in
            let selectedCandidate: Int? = if case .candidate(let value) = segment.choice { value } else { nil }
            let selectedVariant: Int? = if case .variant(let value) = segment.choice { value } else { nil }
            guard index == lattice.focusedIndex else {
                // 注目していない文節は幹だけ．迷う文節には次の候補を 1 つ添え，見るだけで気づけるようにする
                let preview = segment.isConfident || segment.isDecided
                    ? nil
                    : segment.candidates.first { $0.text != segment.selected.text }?.text
                var column = LatticePanel.Column(text: segment.selected.text, isFocused: false, isUncertain: !segment.isConfident,
                                                 isDecided: segment.isDecided, preview: preview)
                column.isCorrected = isCorrected(segment, changed: corrected)
                return column
            }
            // 選んでいる候補が見えるよう，下の枝は選んでいる位置を含むページを切り出す
            let pageStart = (selectedCandidate ?? 0) / perSegment * perSegment
            let page = segment.candidates[pageStart..<min(pageStart + perSegment, segment.candidates.count)]
            position = pageStart + 1
            total = segment.candidates.count
            var column = LatticePanel.Column(
                text: segment.selected.text,
                alternatives: page.map { $0.commandKind == nil ? $0.text : LauncherCommand.title(ofCandidateText: $0.text) },
                selectedAlternative: selectedCandidate.map { $0 - pageStart },
                variants: showsVariants ? segment.variants.map(\.text) : [],
                // 字種の行を出さない設定でも，キー(文節だけの字種)で字種を選べる．出さない行の位置は渡さない
                selectedVariant: showsVariants ? selectedVariant : nil,
                isFocused: true,
                isUncertain: !segment.isConfident,
                isDecided: segment.isDecided
            )
            column.isCorrected = isCorrected(segment, changed: corrected)
            column.alternativeNotes = page.map { candidate in
                switch candidate.origin {
                case .asTyped: asTypedNote
                case .correction: correctedNote
                case .command: CandidatePanel.commandAnnotation
                default: candidate.comment.map(commentTag)
                }
            }
            if recalled, pageStart == 0, column.alternativeNotes.first == .some(nil) { column.alternativeNotes[0] = CandidatePanel.recalledAnnotation }
            // コメントのある候補が無いページでは送らない
            if page.contains(where: hasComment) { column.alternativeComments = page.map(hasComment) }
            // コマンドの候補が無いページでは送らない
            if page.contains(where: { $0.commandKind != nil }) { column.alternativeCommands = page.map(\.commandKind) }
            // 添える説明が無いページでは送らない
            var details = page.map(detail)
            if recalled, pageStart == 0, details.first == .some(nil) { details[0] = recalledDetail }
            if details.contains(where: { $0 != nil }) { column.alternativeDetails = details }
            return column
        }
        return LatticePanel(columns: columns, position: position, total: total)
    }

    /// 文節ごとの一覧．注目している文節の候補を縦に並べ，字種は上の種類の行に出す(分岐図の下の枝と上の枝にあたる)
    static func segmentListPanel(for lattice: SegmentLattice, perPage: Int, showsVariants: Bool, corrected: Range<Int>? = nil, recalled: Bool = false,
                                 recalledDetail: String? = nil, reading: String, detail: (Candidate) -> String? = { _ in nil }) -> CandidatePanel {
        let segment = lattice.focused
        let selectedCandidate: Int? = if case .candidate(let value) = segment.choice { value } else { nil }
        let selectedVariant: Int? = if case .variant(let value) = segment.choice { value } else { nil }
        let variants = showsVariants
            ? ScriptVariant.allCases.map { variant in
                CandidatePanel.Variant(label: variant.label, isAvailable: segment.variants.contains { $0.origin == .variant(variant) })
            }
            : []
        let pageStart = (selectedCandidate ?? 0) / perPage * perPage
        let page = pageStart..<min(pageStart + perPage, segment.candidates.count)
        // 打ち間違いを直した部分は，候補の中の当たる語句に補正の下線を引く(読みの位置は文節の中で数え直す)
        let start = segment.readingStart
        let changed = corrected.map { max($0.lowerBound - start, 0)..<max($0.upperBound - start, 0) }.flatMap { $0.isEmpty ? nil : $0 }
        let segmentReading = String(reading.dropFirst(start).prefix(segment.readingLength))
        let entries = page.map { index in
            let candidate = segment.candidates[index]
            if let entry = commandEntry(candidate) { return entry }
            let range = changed.flatMap { CorrectedSpan.textRange(of: CorrectedSpan.pieces(of: candidate, reading: segmentReading, changed: $0)) }
            let annotation: String? = switch candidate.origin {
            case .asTyped: asTypedNote
            case .correction: correctedNote
            default: candidate.comment.map(commentTag) ?? (recalled && index == 0 ? CandidatePanel.recalledAnnotation : nil)
            }
            return CandidatePanel.Entry(text: candidate.text, annotation: annotation, corrected: range, hasComment: hasComment(candidate),
                                        detail: detail(candidate) ?? (recalled && index == 0 ? recalledDetail : nil))
        }
        let variantIndex = selectedVariant.flatMap { index -> Int? in
            guard showsVariants, case .variant(let variant) = segment.variants[index].origin else { return nil }
            return ScriptVariant.allCases.firstIndex(of: variant)
        }
        return CandidatePanel(
            variants: variants,
            selectedVariant: variantIndex,
            entries: entries,
            selectedEntry: selectedCandidate.map { $0 - pageStart },
            focus: selectedVariant == nil ? .candidate : .variants,
            position: (selectedCandidate ?? 0) + 1,
            total: segment.candidates.count,
            note: nil
        )
    }

    /// 文節ごとの一覧で文節を区切っているとき(⇧↓)．区切れる位置ごとに，そこで区切った文節を番号順に並べる(番号キーで選ぶ)
    static func splittingList(pieces: [String]) -> CandidatePanel {
        let entries = (1..<max(pieces.count, 1)).map { position in
            CandidatePanel.Entry(text: pieces[..<position].joined() + splitMark + pieces[position...].joined(), annotation: nil)
        }
        return CandidatePanel(variants: [], selectedVariant: nil, entries: entries, selectedEntry: nil, focus: .candidate,
                              position: 0, total: entries.count, note: nil)
    }

    /// 区切る位置を見せる印
    static let splitMark = "｜"

    /// 表示項目を減らす設定のときの分岐図．文字種の枝は文字種を選んでいるあいだだけ出し，選んでいる候補の先の枝(語の意味・連想)は
    /// 開いたあと(showsDetail)だけ出す．畳んだ枝は中身を除き，畳んでいることを panel に残す(描く側が続きがある印を出す)
    static func reduced(_ panel: LatticePanel, showsDetail: Bool) -> LatticePanel {
        guard panel.association == nil, let focused = panel.columns.firstIndex(where: \.isFocused), panel.columns[focused].split == nil else { return panel }
        var panel = panel
        if panel.columns[focused].selectedVariant == nil, !panel.columns[focused].variants.isEmpty {
            panel.columns[focused].variants = []
            panel.columns[focused].variantKeys = []
            panel.collapsesVariants = true
        }
        if !showsDetail, panel.columns[focused].homophone != nil || panel.associationHint != nil || panel.detail != nil {
            panel.columns[focused].homophone = nil
            panel.associationHint = nil
            panel.detail = nil
            panel.collapsesDetail = true
        }
        return panel
    }

    /// 文節を区切っているとき(⇧↓)の分岐図．注目している文節を区切れる位置で分けて幹に出し，切れ目に番号を振る(SegmentSplitter)．
    /// 番号キーは区切る位置を選ぶので，候補と字種の枝は出さない(枝の番号と取り違えないように)
    static func splitting(_ panel: LatticePanel, pieces: [String]) -> LatticePanel {
        guard let focused = panel.columns.firstIndex(where: \.isFocused) else { return panel }
        var panel = panel
        let column = panel.columns[focused]
        var splitting = LatticePanel.Column(text: column.text, isFocused: true, isUncertain: column.isUncertain, isDecided: column.isDecided)
        splitting.split = .init(pieces: pieces)
        panel.columns[focused] = splitting
        panel.collapsesVariants = false
        panel.collapsesDetail = false
        return panel
    }
}
