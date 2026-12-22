import HajimeDomain

/// 初期設定ウィザードの舞台に出すもの．場面のウィンドウ(pages.json の p)を，本物の候補のウィンドウと同じ中身にする．
/// 描くのは製品の部品(BranchView・CandidateView・NoteView など)で，本物の候補と同じ見た目になる
public enum OnboardingPanel: Sendable, Equatable {
    case tree(LatticePanel)
    case list(CandidatePanel)
    case palette(PalettePanel)
    case note(Note)
    case prediction(Prediction)
    case reading(String)
    /// 製品に部品の無い絵(キーボードや設定の画面など)
    case drawing(OnboardingDrawing)
}

/// 製品に部品の無い絵の種類と中身．四角と文字で描く
public struct OnboardingDrawing: Sendable, Equatable {
    public enum Kind: String, Sendable, CaseIterable {
        case form, table, file, chips, toast, game, privacy, sync
        /// 設定の画面のページ(page は places の名前)
        case settings
        /// 単語か変換マクロ(macro)の登録の行．key と value は欄の文字，chips は開いているチップ，hot は押している所(key・value・braces・add・shortcut かチップの書き方)．
        /// マクロでは，shortcut が割り当てたキー
        case rule
        case keyboard = "kb"
        case switchKeys = "swkeys"
        case thumbKeys = "thumb"
        case handwriting = "hand"
        case calculator = "calcapp"
        case model = "ai"
    }

    public let kind: Kind
    private let source: [String: JSONValue]

    init?(_ source: [String: JSONValue]) {
        guard case .string(let name)? = source["k"], let kind = Kind(rawValue: name) else { return nil }
        self.kind = kind
        self.source = source
    }

    public func text(_ name: String) -> String { source.text(name) }
    public func texts(_ name: String) -> [String] { source.texts(name) }
    public func number(_ name: String) -> Int? { source.number(name) }
    public func isOn(_ name: String) -> Bool { source[name] == .bool(true) }

    /// 行ごとの文(rows)
    public var rows: [[String]] {
        guard case .array(let rows)? = source["rows"] else { return [] }
        return rows.map { row in
            guard case .array(let cells) = row else { return [] }
            return cells.map(OnboardingPlayer.keyText)
        }
    }
}

extension [String: JSONValue] {
    fileprivate func text(_ name: String) -> String { self[name].map(OnboardingPlayer.keyText) ?? "" }

    fileprivate func texts(_ name: String) -> [String] {
        guard case .array(let list)? = self[name] else { return [] }
        return list.map(OnboardingPlayer.keyText)
    }

    fileprivate func number(_ name: String) -> Int? {
        guard case .number(let value)? = self[name] else { return nil }
        return Int(value)
    }

    /// 0 からの位置．-1 は「無い」
    fileprivate func position(_ name: String) -> Int? { number(name).flatMap { $0 < 0 ? nil : $0 } }

    fileprivate func object(_ name: String) -> [String: JSONValue]? {
        guard case .object(let object)? = self[name] else { return nil }
        return object
    }
}

/// 場面の値と，キーの名前を引く先から，舞台に出すものを作る
public struct OnboardingPanelBuilder {
    private let guide: OnboardingGuide
    private let page: OnboardingGuide.Page
    private let get: OnboardingPlayer.Get

    public init(guide: OnboardingGuide, page: OnboardingGuide.Page, get: @escaping OnboardingPlayer.Get) {
        self.guide = guide
        self.page = page
        self.get = get
    }

    public func panel(_ value: JSONValue) -> OnboardingPanel? {
        guard case .object(let source) = value else { return nil }
        return switch source.text("k") {
        case "tree": .tree(tree(source))
        case "list": .list(list(source))
        case "grid": .list(grid(source))
        case "palette": .palette(palette(source))
        case "note":
            .note(Note(tone: source.text("tone") == "fix" ? .correction : .suggestion, title: source.text("title"), subject: source.text("text"),
                       key: key(source.text("key")), keyAction: source.text("act")))
        case "predict": .prediction(Prediction(typed: "", completion: source.text("text"), key: key("Tab")))
        case "reading": .reading(source.text("text"))
        default: OnboardingDrawing(source).map(OnboardingPanel.drawing)
        }
    }

    // MARK: - 設定の値

    private func isOn(_ name: String) -> Bool { get(name) == .bool(true) }

    private func number(_ name: String) -> Double? {
        guard case .number(let value)? = get(name) else { return nil }
        return value
    }

    private func key(_ name: String) -> String {
        guide.macKeyLabel(name, single: get(OnboardingValues.modeSwitch) == .string(ModeSwitchStyle.single.rawValue))
    }

    private func hint(_ source: [String: JSONValue]) -> Note? {
        let pair = source.texts("hint")
        guard pair.count == 2 else { return nil }
        return Note(tone: .info, title: "", key: key(pair[0]), keyAction: pair[1])
    }

    private var meaningPlacement: MeaningPlacement {
        guard case .string(let name)? = get("meaningPlacement") else { return .side }
        return MeaningPlacement(rawValue: name) ?? .side
    }

    /// 選んでいる語の意味(出さない設定の項目は入れない)
    private func meaning(_ source: [String: JSONValue]) -> HomophoneNote? {
        guard isOn("homophoneNotes"), let mean = source.object("mean"), case .array(let senses)? = mean["d"] else { return nil }
        let note = HomophoneNote(word: mean.text("w"), partOfSpeech: PartOfSpeech(name: mean.text("pos")), senses: senses.compactMap { sense in
            guard case .array(let pair) = sense, let meaning = pair.first else { return nil }
            return .init(meaning: OnboardingPlayer.keyText(meaning), example: pair.count > 1 ? OnboardingPlayer.keyText(pair[1]) : nil)
        }, others: mean.texts("h"))
        return note.limited(senseLimit: number("meaningSenseLimit").map { Int($0) } ?? DefaultSettings.meaningSenseLimit,
                            partOfSpeech: isOn("showsPartOfSpeech"), examples: isOn("showsUsageExamples"), homophones: isOn("showsHomophones"))
    }

    // MARK: - 候補

    /// 候補の文字と添え書き．コマンドと絵文字は，本物の候補と同じ印にする
    private struct Entry {
        let text: String
        var annotation: String?
        var command: LauncherCommand.Kind?
        var detail: String?
    }

    private func entries(_ source: [String: JSONValue]) -> [Entry] {
        let notes = source.object("ann")
        let kinds = source.object("cmd")
        let details = isOn("showsEmojiNames") ? source.object("det") : nil
        return source.texts("a").enumerated().map { index, text in
            if text.hasPrefix(DefaultSettings.commandCandidateMark) {
                return Entry(text: LauncherCommand.title(ofCandidateText: text), annotation: CandidatePanel.commandAnnotation, command: .openApplication)
            }
            let note = notes?[String(index)].map(OnboardingPlayer.keyText)
            // 本物の候補では，コマンドの文字に印は付かず，添え書きで分かる．cmd は起動するものの種類(無ければアプリ)
            if note == CandidatePanel.commandAnnotation {
                let kind = kinds?[String(index)].map(OnboardingPlayer.keyText).flatMap(LauncherCommand.Kind.init(rawValue:))
                return Entry(text: text, annotation: note, command: kind ?? .openApplication)
            }
            return Entry(text: text, annotation: note,
                         detail: details?[String(index)].map(OnboardingPlayer.keyText))
        }
    }

    /// ツリー表示．lv は選んでいる段(trunk 文節・cand 候補・variant 文字種・detail 先の枝)
    private func tree(_ source: [String: JSONValue]) -> LatticePanel {
        let level = source.text("lv")
        let isOnTrunk = level.isEmpty || level == "trunk"
        let focus = source.position("f") ?? 0
        let selected = source.position("s") ?? 0
        let limit = max(number("branchCandidatesPerPage").map { Int($0) } ?? Int.max, selected + 1)
        let entries = Array(entries(source).prefix(limit))
        let isFew = source["few"] == .bool(true) && level != "variant"
        let variants = isFew ? [] : source.texts("v")
        let columns = source.texts("seg").enumerated().map { index, segment -> LatticePanel.Column in
            let isUncertain = source.position("u") == index
            guard index == focus else { return .init(text: segment, isFocused: false, isUncertain: isUncertain) }
            // 幹には，選んでいる候補か文字種を出す
            let shown = switch level {
            case "cand" where entries.indices.contains(selected): entries[selected].text
            case "variant" where variants.indices.contains(selected): variants[selected]
            default: segment
            }
            // 打ち直しているあいだは，枝に打ち直す前の候補を薄く出し，どれも選んでいない形にする
            let isEditing = source["edit"] == .bool(true)
            let selectsNothing = isEditing || level == "variant" || entries.isEmpty
            var column = LatticePanel.Column(
                text: isEditing ? segment : shown, alternatives: entries.map(\.text), selectedAlternative: selectsNothing ? nil : (isOnTrunk ? 0 : selected),
                variants: variants, selectedVariant: level == "variant" ? selected : nil, isFocused: true, isUncertain: isUncertain)
            column.isEditing = isEditing
            column.homophone = isEditing ? nil : meaning(source)
            column.usageNote = source.text("use").isEmpty ? nil : source.text("use")
            if entries.contains(where: { $0.annotation != nil }) { column.alternativeNotes = entries.map(\.annotation) }
            if entries.contains(where: { $0.command != nil }) { column.alternativeCommands = entries.map(\.command) }
            if entries.contains(where: { $0.detail != nil }) { column.alternativeDetails = entries.map(\.detail) }
            return column
        }
        // n は候補の全体の数(書いていなければ，並べた候補だけ)
        var panel = LatticePanel(columns: columns, position: source.number("pos") ?? 1, total: max(source.number("n") ?? 0, entries.count), note: hint(source))
        panel.trunkFocused = isOnTrunk
        panel.collapsesVariants = isFew
        panel.meaningPlacement = meaningPlacement
        panel.pageSize = source["n"] == nil ? entries.count : number("branchCandidatesPerPage").map { Int($0) } ?? entries.count
        // 先の枝が閉じているとき(d が無い)も，選んでいる候補の先に丸(st)を出す
        let stations = stations(source)
        panel.collapsesDetail = isFew && !stations.isEmpty
        if !isFew, !stations.isEmpty {
            panel.detail = detail(source.object("d"), of: source, stations: stations, candidates: level == "detail" ? entries.map(\.text) : [], selected: selected)
        }
        return panel
    }

    /// 候補の先の丸．名前は本物の候補と同じ
    private static let allStations: [(station: BranchDetail.Station, setting: String)] = [
        (.init(kind: .meaning, title: IndicatorLabels.branchMeaningTitle), "homophoneNotes"),
        (.init(kind: .association, title: IndicatorLabels.branchAssociationTitle), "association"),
        (.init(kind: .macro, title: IndicatorLabels.branchMacroTitle), "conversionMacros"),
    ]

    /// 選んでいる候補の先に出る丸(st)．出さない設定の丸は除く
    private func stations(_ source: [String: JSONValue]) -> [BranchDetail.Station] {
        source.texts("st").compactMap { name in Self.allStations.first { $0.station.title == name && isOn($0.setting) }?.station }
    }

    /// 候補の先の枝．source は開いた丸の中身(無ければ丸の手前)で，t は st の中の位置．出さない設定の丸を開く場面では，丸の手前にする
    private func detail(_ inside: [String: JSONValue]?, of panel: [String: JSONValue], stations: [BranchDetail.Station], candidates: [String], selected: Int) -> BranchDetail {
        let names = panel.texts("st")
        guard let source = inside, let opened = source.position("t"), names.indices.contains(opened),
              let current = stations.firstIndex(where: { $0.title == names[opened] }) else { return BranchDetail(stations: stations) }
        var detail = BranchDetail(stations: stations, current: current)
        detail.items = source.texts("items")
        detail.selectedItem = detail.items.isEmpty ? nil : source.position("s")
        detail.label = source.text("head")
        detail.group = source.number("g") ?? 1
        detail.groupCount = source.number("gn") ?? 1
        detail.total = source.number("n") ?? detail.items.count
        detail.pageSize = detail.items.count
        detail.candidates = candidates
        detail.selectedCandidate = candidates.isEmpty ? nil : selected
        return detail
    }

    /// 一覧．s が -1 なら，まだ選んでいない(入力中の候補)
    private func list(_ source: [String: JSONValue]) -> CandidatePanel {
        let selected = source.position("s")
        let entries = entries(source).map { CandidatePanel.Entry(text: $0.text, annotation: $0.annotation, command: $0.command, detail: $0.detail) }
        let variants = isOn("showsVariantRow") && selected != nil ? ScriptVariant.allCases.map { CandidatePanel.Variant(label: $0.label, isAvailable: true) } : []
        var panel = CandidatePanel(variants: variants, selectedVariant: nil, entries: entries, selectedEntry: selected, focus: .candidate,
                                   position: selected.map { $0 + (source.number("pos") ?? 1) } ?? 0, total: max(source.number("n") ?? 0, entries.count), note: hint(source))
        panel.homophone = meaning(source)
        panel.meaningPlacement = meaningPlacement
        panel.showsNumbers = selected != nil
        if !source.text("use").isEmpty { panel.note = .info(source.text("use")) }
        return panel
    }

    /// 表に展開した候補．列の数と 1 列の候補の数は設定のとおり
    private func grid(_ source: [String: JSONValue]) -> CandidatePanel {
        guard let grid = page.grid else { return list(source) }
        let rows = max(number("listCandidatesPerPage").map { Int($0) } ?? DefaultSettings.candidatesPerPage, 1)
        let columns = max(number("candidateGridColumns").map { Int($0) } ?? DefaultSettings.candidateGridColumns, 1)
        var source = source
        source["a"] = .array(grid.entries.prefix(rows * columns).map(JSONValue.string))
        var panel = list(source)
        panel.columnLength = rows
        panel.total = grid.total
        panel.variants = []
        return panel
    }

    // MARK: - パレット

    private func palette(_ source: [String: JSONValue]) -> PalettePanel {
        let kind = PaletteItem.Kind.allCases.first { source.text("mode") == "\($0)" } ?? .emoji
        let columns = max(number("paletteColumns").map { Int($0) } ?? DefaultSettings.paletteColumns, 1)
        // 顔文字は 1 マスが広い
        let perRow = min(source.position("cols") ?? columns, columns)
        let selected = source.position("s") ?? 0
        let pinned = source.position("pin")
        let query = source.text("q")
        let cells = source.texts("a").enumerated().map { PalettePanel.Cell(text: $1, name: $1, isPinned: pinned == $0) }
        let heading = query.isEmpty ? source.text("head") : PaletteStrings.results + "　" + PaletteStrings.resultCount(cells.count)
        let rows = stride(from: 0, to: cells.count, by: perRow).enumerated().map { index, start in
            PalettePanel.Row(index: index, cells: Array(cells[start..<min(start + perRow, cells.count)]), startsSection: index == 0, sectionTitle: heading)
        }
        let fields = PalettePanel.PreviewFields(unicodeName: false, readings: isOn("paletteShowsReadings"), shortcodes: false, codePoints: false)
        let info = source.texts("info")
        let showsPreview = isOn("paletteShowsPreview") && info.count >= 2
        let preview = showsPreview ? PalettePanel.Preview(
            text: info[0], name: info[1], readings: fields.readings ? source.texts("readings") : [], onReadings: fields.readings ? source.texts("on") : [],
            kunReadings: fields.readings ? source.texts("kun") : [], isPinned: pinned != nil) : nil
        return PalettePanel(
            modes: PaletteItem.Kind.allCases.map { .init(kind: $0, title: PaletteStrings.title(of: $0), isSelected: $0 == kind) },
            query: query, placeholder: Self.placeholder(of: kind), tabs: query.isEmpty ? Self.tabs(of: kind) : [], heading: heading, rows: rows,
            rowCount: rows.count, firstRow: 0, columns: columns, visibleRows: rows.count, cellsPerRow: perRow,
            selection: .init(row: selected / perRow, column: selected % perRow), preview: preview, showsPreview: showsPreview, previewFields: fields,
            skinTone: .none, skinTonePicker: nil, message: nil, hints: [])
    }

    private static func placeholder(of kind: PaletteItem.Kind) -> String {
        switch kind {
        case .emoji: PaletteStrings.emojiPlaceholder
        case .symbol: PaletteStrings.symbolPlaceholder
        case .kaomoji: PaletteStrings.kaomojiPlaceholder
        case .kanji: PaletteStrings.kanjiPlaceholder
        }
    }

    /// まとまりのタブ．よく使う項目(漢字は最初のまとまり)を選んでいる
    private static func tabs(of kind: PaletteItem.Kind) -> [PalettePanel.Tab] {
        let categories = PaletteCategory.allCases.filter { $0.kind == kind }
        let frequent = PalettePanel.Tab(section: .frequent, title: PaletteStrings.frequent, symbol: PaletteStrings.frequentSymbol, isSelected: true)
        return (kind == .kanji ? [] : [frequent]) + categories.map {
            .init(section: .category($0), title: $0.title, symbol: $0.symbol, isSelected: kind == .kanji && $0 == categories.first)
        }
    }
}
