import Foundation
import HajimeDomain

/// 開いているパレットの状態(R-26)．キーとマウスの操作を受け，ウィンドウに出す内容(PalettePanel)と入れる文字を決める．
///
/// - 文字のキーは探す欄に入る．ローマ字はかなにして，打ったままの英数字とかなの両方で探す(漢字には変換しない)
/// - 矢印でマス目を動き，Tab と ⇧Tab でまとまりを移り，⌃Tab で絵文字・記号・顔文字・漢字を順に切り替える(PaletteKeymap)
/// - Enter で選んでいる文字を入れる．⇧Enter は閉じずに続けて入れる．⌥Enter で肌の色の帯を開く
/// - Esc は肌の色の帯を閉じ，探す語を消し，最後にパレットを閉じる
/// - マス目の並びはデータの順で変えない．ピン留めとよく使う文字はその上に写しとして出し，よく使う文字は開いたときだけ作り直す
///   (開いているあいだに並びが変わると，覚えた位置で選べなくなるため)
/// - 顔文字は広いマスに並べる．ピン留め・よく使う文字・探した結果には，今の種類と同じ仲間(PaletteFamily)の種類だけを出す
/// - 漢字は，探す欄が空なら部首と画数の索引を出す．索引のマスを Enter か押して選ぶと，その部首・画数の漢字のマス目へ進む．
///   Esc(探す語が無いとき)と ⌫ で索引へ戻り，進む前に選んでいた索引のマスを選び直す．探す欄に読みを打つと，音読みと訓読みで漢字を探す
@MainActor
final class PaletteSession {
    /// 操作の結果
    enum Outcome: Equatable {
        /// 表示を出し直す
        case render
        /// 文字を入れる．keepsOpen なら開いたまま表示を出し直す
        case insert(String, keepsOpen: Bool)
        case close
        /// パレットを閉じ，キーは入力先のアプリに渡す(⌘ との組み合わせ)
        case closeAndPassThrough
        /// 何もしない
        case none
    }

    /// 探す欄に打ったキー．かなにする前の形で持ち，打つたびに初めから組み立て直す(一度に消せるように)
    private enum TypedKey {
        case romaji(Character)
        case kana(String)
        case literal(Character)
    }

    private struct Row {
        var section: Int
        var start: Int
        var count: Int
    }

    private let services: PaletteServices
    private let settings: any SettingsReading
    private let keyNames: KeyNameStyle
    private let makeComposition: () -> Composition
    private(set) var kind: PaletteItem.Kind
    /// 探す欄の表示を，日本語入力(かな)と英数入力(打ったまま)のどちらで出すか
    var inputMode: InputMode { didSet { updateQuery() } }
    /// 入力先が，打った内容を覚えてほしくない欄か(InputContext.isPrivate)．入れた文字と選んだ肌の色を記録しない
    var isPrivate = false
    private var keys: [TypedKey] = []
    private var query = PaletteSearch.Query(typed: "")
    private var display = ""
    /// 種類の仲間ごとの，ピン留めした文字とよく使う文字
    private var pinnedItems: [PaletteFamily: [PaletteItem]] = [:]
    private var frequentItems: [PaletteFamily: [PaletteItem]] = [:]
    /// 漢字のパレットで見ている場所
    private var kanjiLocation = KanjiLocation.index
    private var sections: [PaletteSection] = []
    private var rows: [Row] = []
    private var selection: PalettePanel.Position?
    private var firstRow = 0
    /// 肌の色の帯．forDefault なら既定の肌の色を選ぶ帯，そうでなければ選んでいる絵文字の帯
    private var picker: (forDefault: Bool, selected: Int)?
    /// 前に出した内容のうち，動き(PalettePanel.Motion)を決めるのに使うもの
    private var shown: Shown?

    private struct Shown {
        var kind: PaletteItem.Kind
        var location: KanjiLocation
        var query: String
        var rowCount: Int
        var firstRow: Int
        var selection: PalettePanel.Position?
        var tabs: [PaletteSection.Kind]
        var selectedTab: PaletteSection.Kind?
        var hasPicker: Bool
        var preview: (text: String, isPinned: Bool)?
    }

    init(kind: PaletteItem.Kind, inputMode: InputMode, services: PaletteServices, settings: any SettingsReading, keyNames: KeyNameStyle,
         makeComposition: @escaping () -> Composition) {
        self.kind = kind
        self.inputMode = inputMode
        self.services = services
        self.settings = settings
        self.keyNames = keyNames
        self.makeComposition = makeComposition
        refreshShortcuts()
        rebuild()
    }

    private var index: PaletteIndex? { services.catalog.index }
    private var columns: Int { settings.current.paletteColumns }
    /// 今の種類で見せるマス目の行の数．設定の行の数に，説明の欄がいちばん高い種類(絵文字)より低い分を回した行を足す(PaletteWindowLayout)
    private var visibleRows: Int {
        let rows = settings.current.paletteRows
        guard settings.current.paletteShowsPreview else { return rows }
        let tile = LayoutTokens.Palette.tileSize
        let height = PalettePreviewLayout.height(fields: previewFields, kind: kind, tileHeight: tile, metrics: .tokens)
        let windowHeight = PalettePreviewLayout.windowHeight(fields: previewFields, tileHeight: tile, metrics: .tokens)
        return rows + PaletteWindowLayout.extraRows(previewHeight: height, windowPreviewHeight: windowHeight, cellSize: settings.current.paletteCellSize)
    }
    private var shape: PaletteCellShape { kind.cellShape }
    private var family: PaletteFamily { kind.family }
    /// 漢字の索引から進んだ先(部首・画数の漢字)を見ているか．探しているあいだは探した結果を見ている
    private var isInsideKanjiIndex: Bool { kind == .kanji && kanjiLocation != .index && query.isEmpty }
    private var cellsPerRow: Int { cellsPerRow(for: shape) }

    /// 1 行のマスの数．広いマスは列の数を DefaultSettings.paletteWideCellSpan で割った数
    private func cellsPerRow(for shape: PaletteCellShape) -> Int {
        switch shape {
        case .square: columns
        case .wide: max(columns / DefaultSettings.paletteWideCellSpan, 1)
        }
    }

    // MARK: - キー

    func handle(_ event: KeyEvent) -> Outcome {
        if let command = PaletteKeymap.command(for: event) {
            return perform(command)
        }
        if event.modifiers.contains(.command) { return .closeAndPassThrough }
        if picker != nil { picker = nil }
        // ⌃・⌥ との組み合わせは文字として打たない(データに無い組み合わせは何もしない)
        guard !event.modifiers.contains(.control), !event.modifiers.contains(.option) else { return .none }
        switch event.key {
        case .character(let character):
            let current = settings.current
            return type(character, kana: inputMode == .japanese ? current.inputStyle.kana(for: event, settings: current) : nil)
        case .space:
            // 英語の名前は語を空白で区切るので，打ち始めたあとの空白は探す語に入れる
            guard !keys.isEmpty else { return .none }
            return type(" ", kana: nil)
        default:
            return .none
        }
    }

    /// 探す語に 1 文字足す．kana は，かな入力で打ったキーのかな
    private func type(_ character: Character, kana: String?) -> Outcome {
        guard keys.count < DefaultSettings.maximumPaletteQueryLength else { return .none }
        if let kana {
            keys.append(.kana(kana))
        } else if character.isASCII, character.isLetter || character == "-" {
            keys.append(.romaji(Character(character.lowercased())))
        } else {
            keys.append(.literal(character))
        }
        updateQuery()
        // 「:bow:」のように閉じたショートコードがそのまま当たれば，選ばずに入れる
        if character == ":", let pattern = query.shortcodePattern, !pattern.isEmpty, query.typed.count > 2,
           let item = index?.catalog.item(forShortcode: pattern) {
            return insert(item, keepsOpen: false)
        }
        rebuild()
        return .render
    }

    private func perform(_ command: PaletteCommand) -> Outcome {
        if let current = picker {
            switch command {
            case .moveLeft:
                picker?.selected = max(current.selected - 1, 0)
                return .render
            case .moveRight:
                picker?.selected = min(current.selected + 1, SkinTone.allCases.count - 1)
                return .render
            case .insert, .insertAndContinue:
                return choose(SkinTone.allCases[current.selected], keepsOpen: command == .insertAndContinue)
            case .cancel, .skinTone:
                picker = nil
                return .render
            default:
                picker = nil
            }
        }
        switch command {
        case .insert, .insertAndContinue:
            guard let entry = selectedEntry else { return .none }
            return choose(entry, keepsOpen: command == .insertAndContinue)
        case .moveUp: return move { position in self.vertical(from: position, by: -1) }
        case .moveDown: return move { position in self.vertical(from: position, by: 1) }
        case .moveLeft: return move(horizontal(-1))
        case .moveRight: return move(horizontal(1))
        case .pageUp: return move { position in self.vertical(from: position, by: -self.visibleRows) }
        case .pageDown: return move { position in self.vertical(from: position, by: self.visibleRows) }
        case .first:
            return move { _ in self.rows.isEmpty ? nil : PalettePanel.Position(row: 0, column: 0) }
        case .last:
            return move { _ in self.rows.last.map { PalettePanel.Position(row: self.rows.count - 1, column: $0.count - 1) } }
        case .nextSection: return moveToSection(offset: 1)
        case .previousSection: return moveToSection(offset: -1)
        case .switchKind:
            let kinds = PaletteItem.Kind.allCases
            let next = ((kinds.firstIndex(of: kind) ?? 0) + 1) % kinds.count
            switchKind(to: kinds[next])
            return .render
        case .skinTone:
            guard let item = selectedItem, item.hasSkinTones else { return .none }
            let tone = services.usage.usage.effectiveSkinTone(for: item.text)
            picker = (false, SkinTone.allCases.firstIndex(of: tone) ?? 0)
            return .render
        case .pin:
            togglePin()
            return .render
        case .deleteBackward:
            guard !keys.isEmpty else { return leaveKanjiLocation() ? .render : .none }
            keys.removeLast()
            updateQuery()
            rebuild()
            return .render
        case .cancel:
            guard keys.isEmpty else {
                keys = []
                updateQuery()
                rebuild()
                return .render
            }
            return leaveKanjiLocation() ? .render : .close
        }
    }

    // MARK: - マウス

    func perform(_ target: PaletteTarget) -> Outcome {
        switch target {
        case .cell(let position):
            guard let entry = entry(at: position) else { return .none }
            selection = position
            picker = nil
            return choose(entry, keepsOpen: false)
        case .hover(let position):
            // 肌の色の帯を出しているあいだは動かさない(帯はその絵文字の色を選ぶもので，下のマスに移ると別の絵文字に色が付く)
            guard picker == nil, entry(at: position) != nil, selection != position else { return .none }
            selection = position
            return .render
        case .tab(let section):
            // 部首・画数の漢字を見ているときのタブは索引のタブなので，索引へ戻ってから移る
            if isInsideKanjiIndex, tabKinds.contains(section) {
                kanjiLocation = .index
                rebuild()
            }
            guard let target = sections.firstIndex(where: { $0.kind == section }) else { return .none }
            return moveToSection(target)
        case .mode(let kind):
            guard kind != self.kind else { return .none }
            switchKind(to: kind)
            return .render
        case .scroll(let delta):
            let scrolled = min(max(firstRow + delta, 0), maximumFirstRow)
            guard scrolled != firstRow else { return .none }
            firstRow = scrolled
            return .render
        case .skinTone(let tone):
            guard picker != nil else { return .none }
            return choose(tone, keepsOpen: false)
        case .skinToneButton:
            picker = picker?.forDefault == true ? nil : (true, SkinTone.allCases.firstIndex(of: services.usage.usage.defaultSkinTone) ?? 0)
            return .render
        case .pin:
            togglePin()
            return .render
        case .close:
            return .close
        }
    }

    // MARK: - 入れる

    /// マスを選んだ．入れる文字のマスなら入れ，漢字の索引のマスならその部首・画数の漢字へ進む
    private func choose(_ entry: PaletteEntry, keepsOpen: Bool) -> Outcome {
        if let item = entry.item { return insert(item, keepsOpen: keepsOpen) }
        guard let destination = PaletteKanjiBrowser.destination(of: entry) else { return .none }
        kanjiLocation = destination
        picker = nil
        rebuild()
        return .render
    }

    /// 部首・画数の漢字を見ているなら索引へ戻り，進む前に選んでいた索引のマスを選び直す．索引にいれば何もせず false
    private func leaveKanjiLocation() -> Bool {
        guard isInsideKanjiIndex, let table = index?.kanji else { return false }
        let entry = PaletteKanjiBrowser(table: table).entry(for: kanjiLocation)
        kanjiLocation = .index
        picker = nil
        rebuild()
        if let entry, let position = position(where: { $0 == entry }) {
            selection = position
            // 索引の中ほどのマスへ戻っても，そのまとまりが見えるよう，選んだ行をウィンドウの中に入れる
            ensureVisible()
        }
        return true
    }

    private func insert(_ item: PaletteItem, keepsOpen: Bool, tone: SkinTone? = nil) -> Outcome {
        let tone = tone ?? services.usage.usage.effectiveSkinTone(for: item.text)
        let text = item.text(skinTone: tone)
        let searched = query.isEmpty ? nil : query
        let records = settings.current.paletteRecordsHistory && !settings.current.learningPaused && !isPrivate
        let now = services.now()
        let kind = self.kind
        services.usage.update { usage in
            if records { usage.record(item.text, query: searched, at: now) }
            usage.lastKind = kind
        }
        picker = nil
        let keeps = keepsOpen || !settings.current.paletteClosesAfterInsert
        if keeps, query.shortcodePattern != nil, query.typed.hasSuffix(":") {
            // 閉じたショートコードで入れたら，続けて次のショートコードを打てるよう探す欄を空ける
            keys = []
            updateQuery()
            rebuild()
        }
        return .insert(text, keepsOpen: keeps)
    }

    /// 肌の色の帯で選んだ．絵文字の帯なら，その肌の色を覚えて入れる．既定の帯なら既定にする
    private func choose(_ tone: SkinTone, keepsOpen: Bool) -> Outcome {
        guard let current = picker else { return .none }
        picker = nil
        if current.forDefault {
            services.usage.update { $0.defaultSkinTone = tone }
            return .render
        }
        guard let item = selectedItem else { return .render }
        let text = item.text
        if !isPrivate { services.usage.update { $0.setSkinTone(tone, for: text) } }
        return insert(item, keepsOpen: keepsOpen, tone: tone)
    }

    private func togglePin() {
        guard let item = selectedItem else { return }
        let text = item.text
        services.usage.update { usage in
            if usage.isPinned(text) { usage.unpin(text) } else { usage.pin(text) }
        }
        refreshShortcuts(refreshingFrequent: false)
        rebuild(keepingSelection: true)
    }

    // MARK: - 中身

    private var selectedEntry: PaletteEntry? { selection.flatMap(entry(at:)) }
    private var selectedItem: PaletteItem? { selectedEntry?.item }

    /// 入力先に組み立て中の文字として出す文字(PaletteServices.showsSelectionInClient)．Enter で入れる文字と同じにする．
    /// 漢字の索引のマスを選んでいるあいだはマスの文字(部首・画数)を出す(組み立て中の文字が無いと，入力先のアプリにもキーが効く)．
    /// 選べる文字が無ければ(探しても見つからない)探す欄の文字
    var clientText: String {
        guard let item = selectedItem else { return selectedEntry.map(Self.cellText) ?? display }
        if let picker, !picker.forDefault { return item.text(skinTone: SkinTone.allCases[picker.selected]) }
        return item.text(skinTone: services.usage.usage.effectiveSkinTone(for: item.text))
    }

    private func entry(at position: PalettePanel.Position) -> PaletteEntry? {
        guard rows.indices.contains(position.row), position.column >= 0, position.column < rows[position.row].count else { return nil }
        let row = rows[position.row]
        return sections[row.section].entries[row.start + position.column]
    }

    private func switchKind(to kind: PaletteItem.Kind) {
        self.kind = kind
        picker = nil
        rebuild()
    }

    /// ピン留めとよく使う文字を作る．よく使う文字は開いたときだけ，種類の仲間ごとに作り直す
    private func refreshShortcuts(refreshingFrequent: Bool = true) {
        guard let index else { return }
        let usage = services.usage.usage
        // 文字を，その仲間の項目にする．漢字は漢字のデータから，ほかは絵文字と記号と顔文字のデータから引く(仲間の違う文字は nil)
        let item: (String, PaletteFamily) -> PaletteItem? = { text, family in
            if family == .kanji { return index.kanji.kanji(for: text).map(PaletteKanjiBrowser.item) }
            return index.catalog.item(for: text).flatMap { $0.kind.family == family ? $0 : nil }
        }
        for family in PaletteFamily.allCases {
            pinnedItems[family] = usage.pinned.compactMap { item($0, family) }
        }
        guard refreshingFrequent else { return }
        frequentItems = [:]
        guard settings.current.paletteRecordsHistory else { return }
        let now = services.now()
        let pinned = Set(usage.pinned)
        for family in PaletteFamily.allCases {
            let count = settings.current.paletteFrequentRows * cellsPerRow(for: family.cellShape)
            guard count > 0 else { continue }
            var row: [String] = []
            services.usage.update {
                row = $0.refreshFrequentRow(count: count, at: now, excluding: pinned, family: family) { item($0, family) != nil }
            }
            frequentItems[family] = row.compactMap { item($0, family) }
        }
    }

    private func updateQuery() {
        var composition = makeComposition()
        var typed = ""
        for key in keys {
            switch key {
            case .romaji(let character):
                composition.insertRomaji(character)
                typed.append(character)
            case .kana(let kana):
                composition.insertKana(kana)
            case .literal(let character):
                composition.insertLiteral(String(character))
                typed.append(character)
            }
        }
        // かなになった部分だけを読みとして探す(英語の綴りをローマ字として読んだもの「sみぇ」は読みにしない)
        let isKana = !composition.kana.isEmpty && composition.kana.unicodeScalars.allSatisfy { (0x3041...0x3096).contains($0.value) || $0 == "ー" }
        query = PaletteSearch.Query(typed: typed, kana: isKana ? composition.kana : "")
        // 英数入力・ショートコード・かなにならない綴りは打ったままを見せる
        let showsTyped = inputMode == .direct || typed.hasPrefix(":") || (!composition.kana.isEmpty && !isKana)
        display = showsTyped && !typed.isEmpty ? typed : composition.displayReading
    }

    /// まとまりとマス目の行を作り直す．keepingSelection なら，選んでいた文字を(ピン留めの行が増減しても)同じまとまりで選んだままにし，
    /// 画面の同じ行に残るようスクロールの位置も合わせる
    private func rebuild(keepingSelection: Bool = false) {
        let previous: (section: PaletteSection.Kind, text: String, row: Int)? = keepingSelection ? selection.flatMap { position in
            selectedItem.map { (sections[rows[position.row].section].kind, $0.text, position.row) }
        } : nil
        if let index {
            let shortcuts = [PaletteSection(kind: .pinned, items: pinnedItems[family] ?? []), PaletteSection(kind: .frequent, items: frequentItems[family] ?? [])]
            if kind == .kanji {
                // 漢字は索引(部首・画数)か，索引から進んだ先の漢字．探しているあいだは読みで探した漢字
                let browser = PaletteKanjiBrowser(table: index.kanji)
                if !query.isEmpty {
                    sections = [PaletteSection(kind: .results, items: index.kanji.search(query).map(PaletteKanjiBrowser.item))]
                } else {
                    sections = (kanjiLocation == .index ? shortcuts : []) + browser.sections(at: kanjiLocation)
                }
            } else if query.isEmpty {
                sections = shortcuts
                    + index.catalog.categories.filter { $0.kind == kind }.map { PaletteSection(kind: .category($0), items: index.catalog.items(in: $0)) }
            } else {
                let usage = services.usage.usage
                let ranking = PaletteSearch.Ranking(
                    usage: settings.current.paletteRecordsHistory ? usage.scores(at: services.now()) : [:],
                    learned: settings.current.paletteRecordsHistory ? usage.learnedChoices(for: query) : [],
                    pinned: Set(usage.pinned), preferredKind: kind)
                sections = [PaletteSection(kind: .results, items: index.search.search(query, ranking: ranking, shape: shape))]
            }
            sections.removeAll { $0.entries.isEmpty }
        } else {
            sections = []
        }
        rows = []
        let perRow = cellsPerRow
        for (sectionIndex, section) in sections.enumerated() {
            for start in stride(from: 0, to: section.entries.count, by: perRow) {
                rows.append(Row(section: sectionIndex, start: start, count: min(perRow, section.entries.count - start)))
            }
        }
        if let previous, let position = position(of: previous.text, preferring: previous.section) {
            selection = position
            firstRow += position.row - previous.row
        } else {
            selection = rows.isEmpty ? nil : PalettePanel.Position(row: 0, column: 0)
            firstRow = 0
        }
        firstRow = min(firstRow, maximumFirstRow)
        ensureVisible()
    }

    /// 文字のマスの位置．prefer のまとまりにあればそこを，無ければ最初に出てくるところを返す
    private func position(of text: String, preferring preferred: PaletteSection.Kind) -> PalettePanel.Position? {
        position(where: { $0.item?.text == text }, preferring: preferred)
    }

    /// matches に当たるマスの位置．preferred の種類のまとまりにあればそこを，無ければ最初に出てくるところを返す
    private func position(where matches: (PaletteEntry) -> Bool, preferring preferred: PaletteSection.Kind? = nil) -> PalettePanel.Position? {
        var fallback: PalettePanel.Position?
        for (rowIndex, row) in rows.enumerated() {
            guard let column = sections[row.section].entries[row.start..<(row.start + row.count)].firstIndex(where: matches) else { continue }
            let position = PalettePanel.Position(row: rowIndex, column: column - row.start)
            if preferred == nil || sections[row.section].kind == preferred { return position }
            if fallback == nil { fallback = position }
        }
        return fallback
    }

    // MARK: - 動く

    private var maximumFirstRow: Int { max(rows.count - visibleRows, 0) }

    private func move(_ next: (PalettePanel.Position) -> PalettePanel.Position?) -> Outcome {
        guard let current = selection, let target = next(current), target != current else { return .none }
        selection = target
        ensureVisible()
        return .render
    }

    private func horizontal(_ step: Int) -> (PalettePanel.Position) -> PalettePanel.Position? {
        { position in
            let column = position.column + step
            if column >= 0, column < self.rows[position.row].count { return PalettePanel.Position(row: position.row, column: column) }
            let row = position.row + step
            guard self.rows.indices.contains(row) else { return nil }
            return PalettePanel.Position(row: row, column: step > 0 ? 0 : self.rows[row].count - 1)
        }
    }

    private func vertical(from position: PalettePanel.Position, by step: Int) -> PalettePanel.Position? {
        guard !rows.isEmpty else { return nil }
        let row = min(max(position.row + step, 0), rows.count - 1)
        return PalettePanel.Position(row: row, column: min(position.column, rows[row].count - 1))
    }

    /// 次か前のまとまりへ移る．前へ移るときは，まとまりの途中にいればそのまとまりの頭へ移る
    private func moveToSection(offset: Int) -> Outcome {
        guard !sections.isEmpty, query.isEmpty else { return .none }
        let current = selection.map { rows[$0.row].section } ?? 0
        if offset < 0, let selection, let head = rows.firstIndex(where: { $0.section == current }), selection != PalettePanel.Position(row: head, column: 0) {
            return moveToSection(current)
        }
        return moveToSection((current + offset + sections.count) % sections.count)
    }

    /// まとまりの先頭のマスを選び，まとまりがウィンドウの上から始まるようにスクロールする
    private func moveToSection(_ sectionIndex: Int) -> Outcome {
        guard let row = rows.firstIndex(where: { $0.section == sectionIndex }) else { return .none }
        selection = PalettePanel.Position(row: row, column: 0)
        firstRow = min(row, maximumFirstRow)
        picker = nil
        return .render
    }

    private func ensureVisible() {
        guard let row = selection?.row else { return }
        if row < firstRow { firstRow = row }
        if row >= firstRow + visibleRows { firstRow = row - visibleRows + 1 }
        firstRow = min(max(firstRow, 0), maximumFirstRow)
    }

    // MARK: - 表示

    func panel() -> PalettePanel {
        let usage = services.usage.usage
        let pinned = Set(usage.pinned)
        let cellText: (PaletteItem) -> String = { $0.text(skinTone: usage.effectiveSkinTone(for: $0.text)) }
        let visible = rows.indices.dropFirst(firstRow).prefix(visibleRows)
        let panelRows = visible.map { index in
            let row = rows[index]
            let section = sections[row.section]
            let cells = section.entries[row.start..<(row.start + row.count)].map { entry -> PalettePanel.Cell in
                if let item = entry.item { return PalettePanel.Cell(text: cellText(item), name: Self.spokenName(of: item), isPinned: pinned.contains(item.text)) }
                return PalettePanel.Cell(text: Self.cellText(entry), name: Self.spokenName(of: entry))
            }
            return PalettePanel.Row(index: index, cells: cells, startsSection: row.start == 0, sectionTitle: self.heading(of: section))
        }
        let currentSection = selection.map { rows[$0.row].section } ?? (rows.indices.contains(firstRow) ? rows[firstRow].section : nil)
        // 部首・画数の漢字を見ているあいだは，その索引のタブを選んだ形にする
        let currentTab = isInsideKanjiIndex ? PaletteKanjiBrowser.category(of: kanjiLocation).map(PaletteSection.Kind.category)
            : currentSection.map { sections[$0].kind }
        let tabs = tabKinds.map { PalettePanel.Tab(section: $0, title: $0.title, symbol: Self.symbol(of: $0), isSelected: $0 == currentTab) }
        let heading: String
        if !query.isEmpty {
            heading = PaletteStrings.results + "　" + PaletteStrings.resultCount(sections.first?.entries.count ?? 0)
        } else {
            heading = rows.indices.contains(firstRow) ? self.heading(of: sections[rows[firstRow].section]) : ""
        }
        let message: String? = index == nil ? PaletteStrings.loading : (rows.isEmpty && !query.isEmpty ? PaletteStrings.notFound : nil)
        let selected = selectedItem
        let shownPreview = settings.current.paletteShowsPreview ? selectedEntry.flatMap { self.preview(of: $0, text: cellText, pinned: pinned) } : nil
        var panel = PalettePanel(
            modes: PaletteItem.Kind.allCases.map { PalettePanel.Mode(kind: $0, title: PaletteStrings.title(of: $0), isSelected: $0 == kind) },
            query: display,
            placeholder: PaletteStrings.placeholder(of: kind),
            tabs: tabs, heading: heading, rows: panelRows, rowCount: rows.count, firstRow: firstRow,
            columns: columns, visibleRows: visibleRows, cellsPerRow: cellsPerRow, selection: selection,
            preview: shownPreview,
            showsPreview: settings.current.paletteShowsPreview,
            previewFields: previewFields,
            skinTone: usage.defaultSkinTone,
            skinTonePicker: picker.map { current in
                let sample = current.forDefault ? nil : selected
                return PalettePanel.SkinTonePicker(options: SkinTone.allCases.map { tone in
                    sample.map { $0.text(skinTone: tone) } ?? Self.defaultToneSample(tone)
                }, selected: current.selected)
            },
            message: message,
            hints: hints(for: selectedEntry))
        let next = Shown(kind: kind, location: kind == .kanji ? kanjiLocation : .index, query: display, rowCount: rows.count, firstRow: firstRow, selection: selection, tabs: tabs.map(\.section),
                         selectedTab: tabs.first { $0.isSelected }?.section, hasPicker: picker != nil,
                         preview: selected.map { ($0.text, pinned.contains($0.text)) })
        panel.motion = shown.map { Self.motion(from: $0, to: next) } ?? PalettePanel.Motion()
        shown = next
        return panel
    }

    /// 前に出した内容から今の内容への動き．同じ内容を出し直したときは動かない
    private static func motion(from old: Shown, to new: Shown) -> PalettePanel.Motion {
        var motion = PalettePanel.Motion()
        let sameContent = old.kind == new.kind && old.location == new.location && old.query == new.query && old.rowCount == new.rowCount
        if sameContent, old.firstRow == new.firstRow, let from = old.selection, from != new.selection {
            motion.selectionFrom = from
        }
        if old.kind != new.kind {
            motion.modeFrom = old.kind
            let kinds = PaletteItem.Kind.allCases
            motion.content = (kinds.firstIndex(of: new.kind) ?? 0) > (kinds.firstIndex(of: old.kind) ?? 0) ? .next : .previous
        } else if old.location != new.location, old.query == new.query {
            // 漢字の索引から部首・画数の漢字へ進んだら中身を左へ，索引へ戻ったら右へ送る
            motion.content = new.location == .index ? .previous : .next
        } else if sameContent, abs(new.firstRow - old.firstRow) >= DefaultSettings.paletteJumpRows {
            // 何行も飛んだ(まとまりのタブ・Tab・Home・End)ときだけ中身を送る．1 行ずつのスクロールでは送らない
            motion.content = new.firstRow > old.firstRow ? .down : .up
        }
        if old.tabs == new.tabs, !new.tabs.isEmpty, let from = old.selectedTab, from != new.selectedTab {
            motion.tabFrom = from
        }
        motion.opensPicker = !old.hasPicker && new.hasPicker
        if let before = old.preview, let after = new.preview, before.text == after.text, before.isPinned != after.isPinned {
            motion.togglesPin = true
        }
        return motion
    }

    private var previewFields: PalettePanel.PreviewFields {
        let current = settings.current
        return PalettePanel.PreviewFields(unicodeName: current.paletteShowsUnicodeName, readings: current.paletteShowsReadings,
                                          shortcodes: current.paletteShowsShortcodes, codePoints: current.paletteShowsCodePoints)
    }

    /// 選んでいるマスの説明．漢字は漢字のデータから部首・画数・読みを引き，索引のマスは部首の名前か画数を出す
    private func preview(of entry: PaletteEntry, text: (PaletteItem) -> String, pinned: Set<String>) -> PalettePanel.Preview? {
        let table = index?.kanji
        switch entry {
        case .item(let item):
            if item.kind == .kanji, let table, let kanji = table.kanji(for: item.text) {
                return PalettePanel.Preview(kanji: kanji, radical: table.radical(kanji.radical), fields: previewFields, isPinned: pinned.contains(item.text))
            }
            return PalettePanel.Preview(item: item, text: text(item), fields: previewFields, isPinned: pinned.contains(item.text))
        case .radical(let radical):
            return PalettePanel.Preview(radical: radical, fields: previewFields)
        case .strokeCount(let strokes):
            return PalettePanel.Preview(strokeCount: strokes, kanjiCount: table?.kanji(withStrokes: strokes).count ?? 0)
        }
    }

    /// タブにするまとまりの種類(並びの順)．探しているあいだはタブを出さない．
    /// 漢字の索引から進んだ先でも索引のタブを出しておき，タブで索引へ戻れるようにする
    private var tabKinds: [PaletteSection.Kind] {
        guard query.isEmpty, !sections.isEmpty else { return [] }
        if isInsideKanjiIndex {
            let shortcuts: [(PaletteSection.Kind, Bool)] = [(.pinned, pinnedItems[family]?.isEmpty == false), (.frequent, frequentItems[family]?.isEmpty == false)]
            return shortcuts.filter(\.1).map(\.0) + [.category(.radicals), .category(.strokeCounts)]
        }
        var kinds: [PaletteSection.Kind] = []
        for section in sections where !kinds.contains(section.kind) { kinds.append(section.kind) }
        return kinds
    }

    /// まとまりの見出し．漢字は，見ている場所(「魚部」「12 画」)か索引の種類(「部首」)に，まとまりの名前を続ける
    private func heading(of section: PaletteSection) -> String {
        guard let label = section.label else { return section.title }
        let place = isInsideKanjiIndex ? index.flatMap { PaletteKanjiBrowser(table: $0.kanji).title(of: kanjiLocation) } : section.kind.title
        return place.map { PaletteStrings.heading($0, label) } ?? label
    }

    private func hints(for selected: PaletteEntry?) -> [PalettePanel.Hint] {
        let item = selected?.item
        // 漢字の索引のマスは入れる文字ではないので，進むキーだけを案内する
        let isIndexCell = selected != nil && item == nil
        var commands: [(PaletteCommand, String)] = [(.insert, isIndexCell ? PaletteStrings.open : PaletteStrings.insert), (.nextSection, PaletteStrings.category),
                                                    (.switchKind, PaletteStrings.switchKind)]
        if !isIndexCell { commands.append((.insertAndContinue, PaletteStrings.insertAndContinue)) }
        if item?.hasSkinTones == true { commands.append((.skinTone, PaletteStrings.skinTone)) }
        if !isIndexCell { commands.append((.pin, PaletteStrings.pin)) }
        if isInsideKanjiIndex {
            // 索引へ戻るキーは，案内が足元に収まらなくても見えるよう，入れるキーのすぐ後ろに出す
            commands.insert((.cancel, PaletteStrings.back), at: 1)
        } else {
            commands.append((.cancel, PaletteStrings.close))
        }
        if !query.isEmpty { commands.removeAll { $0.0 == .nextSection } }
        return commands.compactMap { command, action in
            PaletteKeymap.stroke(for: command).map { PalettePanel.Hint(key: $0.label(style: keyNames), action: action) }
        }
    }

    /// 読み上げに使う名前．日本語の名前が無ければ英語の名前，それも無ければ文字そのもの．漢字は字に読みを続ける
    private static func spokenName(of item: PaletteItem) -> String {
        if item.kind == .kanji {
            let readings = item.readings.prefix(DefaultSettings.palettePreviewReadings).joined(separator: PaletteStrings.readingSeparator)
            return readings.isEmpty ? item.text : item.text + " " + readings
        }
        return [item.japaneseName, item.englishName].first { !$0.isEmpty } ?? item.text
    }

    /// 漢字の索引のマスの読み上げに使う名前(「魚部」「12 画」)
    private static func spokenName(of entry: PaletteEntry) -> String {
        switch entry {
        case .item(let item): spokenName(of: item)
        case .radical(let radical): PaletteStrings.radical(radical.text)
        case .strokeCount(let strokes): PaletteStrings.strokes(strokes)
        }
    }

    /// 漢字の索引のマスに描く文字(部首の字・画数の数字)
    private static func cellText(_ entry: PaletteEntry) -> String {
        switch entry {
        case .item(let item): item.text
        case .radical(let radical): radical.text
        case .strokeCount(let strokes): String(strokes)
        }
    }

    private static func symbol(of section: PaletteSection.Kind) -> String {
        switch section {
        case .pinned: PaletteStrings.pinnedSymbol
        case .frequent: PaletteStrings.frequentSymbol
        case .category(let category): category.symbol
        case .results: PaletteStrings.resultsSymbol
        }
    }

    /// 既定の肌の色を選ぶ帯に見せる絵文字
    private static func defaultToneSample(_ tone: SkinTone) -> String {
        PaletteStrings.skinToneSample.text(skinTone: tone)
    }
}
