import Foundation
import HajimeApplication
import HajimeDomain
import HajimeIPC
import HajimeTestSupport
import Testing

/// 絵文字と記号のパレット(R-26)を，Windows のエンジンのプロセスで出し入れする
@MainActor
@Suite("エンジンのプロセスのパレット")
struct EnginePaletteTests {
    private let settings: FakeSettings
    private let service: EngineService
    private let sent: Box<[WireUiCommand]>
    private let usage: FakePaletteUsageStore

    final class Box<Value> {
        var value: Value
        init(_ value: Value) { self.value = value }
    }

    private static let table = [
        ["emoji", "people", "🙇", "0.6", "おじぎする人", "おじぎするひと", "person bowing", "おじぎ", "bow", "bow", ""],
        ["emoji", "people", "👍", "0.6", "サムズアップ", "さむずあっぷ", "thumbs up", "いいね", "good", "+1|thumbsup", ""],
        ["symbol", "arrows", "→", "", "右向矢印", "みぎむきやじるし", "rightwards arrow", "やじるし", "arrow", "", ""],
        ["kaomoji", "greeting", "m(_ _)m", "", "ぺこり", "ぺこり", "", "ぺこり|おじぎ", "", "", ""],
    ].map { $0.joined(separator: "\t") }.joined(separator: "\n")

    /// 漢字のパレットのデータ．部首は魚だけで，漢字は 魚 と 鯖
    private static let kanji = [
        ["radical", "195", "11", "魚", "", "うお|うおへん"],
        ["魚", "195", "0", "11", "ぎょ", "うお|さかな"],
        ["鯖", "195", "8", "19", "せい", "さば"],
    ].map { $0.joined(separator: "\t") }.joined(separator: "\n")

    init() {
        var initial = DefaultSettings.settings
        initial.liveConversion = false
        initial.paletteCellSize = 40
        initial.paletteScale = 1.2
        let settings = FakeSettings(initial)
        let sent = Box<[WireUiCommand]>([])
        let catalog = FakePaletteCatalog(Self.table, kanji: Self.kanji)
        let usage = FakePaletteUsageStore()
        let palette = PaletteServices(catalog: catalog, usage: usage, now: { Date(timeIntervalSince1970: 1_800_000_000) }, showsSelectionInClient: false)
        self.settings = settings
        self.sent = sent
        self.usage = usage
        self.service = EngineService(
            makeSession: { InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: settings, keyNames: .windows, palette: palette) },
            settings: settings,
            ui: { sent.value.append($0) },
            openSettings: { _ in }
        )
    }

    private static let plain = WireModifiers(shift: false, control: false, alt: false)
    private static let field = WireFieldContext(applicationId: "notepad.exe", isSecure: false, caret: WireRect(x: 10, y: 20, width: 1, height: 16))

    private func connect(isCandidateWindow: Bool = false) -> EngineService.ConnectionID {
        let id = service.connect(isCandidateWindow: isCandidateWindow)
        _ = service.handle(WireRequest(id: 1, body: .hello(protocolVersion: WireProtocol.version)), from: id)
        return id
    }

    private func open(_ id: EngineService.ConnectionID) throws -> UInt32 {
        guard case .sessionOpened(let session, _) = service.handle(WireRequest(id: 2, body: .openSession), from: id).body else {
            Issue.record("セッションを作れない")
            throw CancellationError()
        }
        return session
    }

    private func press(_ key: WireKey, _ modifiers: WireModifiers = plain, session: UInt32, from id: EngineService.ConnectionID) -> WireResponseBody {
        service.handle(WireRequest(id: 3, body: .key(session: session, input: WireKeyInput(key: key, modifiers: modifiers, isKeypad: false), context: Self.field)),
                       from: id).body
    }

    private func type(_ text: String, session: UInt32, from id: EngineService.ConnectionID) {
        for character in text { _ = press(.character(text: String(character)), session: session, from: id) }
    }

    private var shownPanel: WirePalettePanel? {
        for command in sent.value.reversed() {
            if case .showPalette(let panel, _) = command { return panel }
            if case .hidePalette = command { return nil }
        }
        return nil
    }

    /// ⌃⌥E(Windows は Ctrl+Alt+E)でパレットを開く
    private func openPalette(session: UInt32, from id: EngineService.ConnectionID) -> WireResponseBody {
        press(.character(text: "e"), WireModifiers(shift: false, control: true, alt: true), session: session, from: id)
    }

    @Test("R-26: Ctrl+Alt+E でパレットを候補ウィンドウに出し，開いているあいだは DLL にすべてのキーを送ってもらう")
    func opens() throws {
        let id = connect()
        let session = try open(id)
        guard case .edit(true, _, let state) = openPalette(session: session, from: id) else {
            Issue.record("パレットのキーを受けない")
            return
        }
        #expect(state.isComposing)
        #expect(state.wakeAfterMilliseconds.map { $0 <= EngineService.candidateClickPollMilliseconds } == true)
        let panel = try #require(shownPanel)
        #expect(panel.cellSize == 40)
        #expect(panel.scale == 1.2)
        #expect(panel.rows.first?.cells.map(\.text) == ["🙇", "👍"])
        #expect(panel.hints.first?.keys == "Enter")
    }

    @Test("R-26: パレットの倍率は範囲に収めて刻みの端数を落とし，等倍なら通信に添えない")
    func paletteScale() {
        var settings = DefaultSettings.settings
        settings.paletteScale = 0.7 + 0.1
        settings.clampToValidRanges()
        #expect(settings.paletteScale == 0.8)
        settings.paletteScale = 3
        settings.clampToValidRanges()
        #expect(settings.paletteScale == DefaultSettings.paletteScaleRange.upperBound)
        settings.paletteScale = .nan
        settings.clampToValidRanges()
        #expect(settings.paletteScale == DefaultSettings.paletteScale)
        let panel = PalettePanel(modes: [], query: "", placeholder: "", tabs: [], heading: "", rows: [], rowCount: 0, firstRow: 0, columns: 9,
                                 visibleRows: 6, cellsPerRow: 9, selection: nil, preview: nil, showsPreview: false,
                                 previewFields: PalettePanel.PreviewFields(), skinTone: .none, skinTonePicker: nil, message: nil, hints: [])
        #expect(WirePalettePanel(panel, cellSize: 36, scale: DefaultSettings.paletteScale).scale == nil)
        #expect(WirePalettePanel(panel, cellSize: 36, scale: 0.5).scale == 0.5)
    }

    @Test("R-26: 説明は見出しの名前・Unicode の名前・名前を定めたところを送り，出す項目の設定も添える")
    func preview() throws {
        try settings.update { $0.paletteShowsShortcodes = false }
        let id = connect()
        let session = try open(id)
        _ = openPalette(session: session, from: id)
        let panel = try #require(shownPanel)
        let preview = try #require(panel.preview)
        #expect(preview.japaneseName == "おじぎする人")
        #expect(preview.nameSource == PaletteStrings.cldrSource)
        #expect(preview.englishName == "PERSON BOWING DEEPLY")
        #expect(preview.englishNameSource == PaletteStrings.unicodeSource)
        #expect(preview.shortcodes.isEmpty)
        #expect(preview.codePoints == "U+1F647")
        #expect(panel.previewFields == WirePalettePreviewFields(unicodeName: true, readings: true, shortcodes: false, codePoints: true))
    }

    @Test("R-26: 探して Enter で選んだ文字を確定し，パレットを閉じる")
    func searchAndInsert() throws {
        let id = connect()
        let session = try open(id)
        _ = openPalette(session: session, from: id)
        type("ojigi", session: session, from: id)
        #expect(shownPanel?.query == "おじぎ")
        guard case .edit(true, let operations, let state) = press(.enter, session: session, from: id) else {
            Issue.record("Enter を受けない")
            return
        }
        #expect(operations.contains(.commit(text: "🙇")))
        #expect(sent.value.last == .hidePalette)
        #expect(!state.isComposing)
    }

    @Test("R-26: 候補ウィンドウでパレットを押した対象は，出しているセッションの次の wake で処理する．ほかの接続からは受けない")
    func pointer() throws {
        let id = connect()
        let session = try open(id)
        let window = connect(isCandidateWindow: true)
        let click = WireRequestBody.choosePalette(target: .cell(row: 0, column: 1))
        // 出していないときは受けない
        #expect(service.handle(WireRequest(id: 10, body: click), from: window).body == .error(code: .malformed))
        _ = openPalette(session: session, from: id)
        #expect(service.handle(WireRequest(id: 11, body: click), from: id).body == .error(code: .malformed))
        #expect(service.handle(WireRequest(id: 12, body: .choosePalette(target: .hover(row: 0, column: 1))), from: window).body == .done)
        #expect(service.handle(WireRequest(id: 13, body: click), from: window).body == .done)
        // 知らないまとまりは無視する
        #expect(service.handle(WireRequest(id: 14, body: .choosePalette(target: .tab(section: "unknown"))), from: window).body == .done)
        guard case .edit(_, let operations, _) = service.handle(WireRequest(id: 15, body: .wake(session: session, context: Self.field)), from: id).body else {
            Issue.record("wake に答えない")
            return
        }
        #expect(operations.contains(.commit(text: "👍")))
        #expect(sent.value.last == .hidePalette)
    }

    @Test("R-26: 入力メニューの「絵文字と記号」は，組み立て中の文字を確定し，前に見ていた種類でパレットを開く")
    func opensFromMenu() throws {
        usage.update { $0.lastKind = .symbol }
        let id = connect()
        let session = try open(id)
        type("kana", session: session, from: id)
        sent.value.removeAll()
        let opened = service.handle(WireRequest(id: 40, body: .openPalette(session: session, context: Self.field)), from: id).body
        guard case .edit(true, let operations, let state) = opened else {
            Issue.record("パレットを開く要求に edit で答えない")
            return
        }
        #expect(operations.contains { if case .commit = $0 { true } else { false } })
        #expect(state.isComposing)
        #expect(shownPanel?.rows.first?.cells.map(\.text) == ["→"])
        #expect(sent.value.contains { if case .showPalette(_, let anchor) = $0 { anchor == Self.field.caret } else { false } })
        #expect(service.snapshot.palette == true)
    }

    @Test("R-26: 入力メニューの「絵文字と記号」は，前に見ていた種類が無ければ絵文字で開く．使わない設定なら開かない")
    func opensFromMenuWithDefaults() throws {
        let id = connect()
        let session = try open(id)
        _ = service.handle(WireRequest(id: 41, body: .openPalette(session: session, context: Self.field)), from: id)
        #expect(shownPanel?.rows.first?.cells.map(\.text) == ["🙇", "👍"])
        _ = press(.escape, session: session, from: id)
        #expect(shownPanel == nil)
        try settings.update { $0.palette = false }
        sent.value.removeAll()
        guard case .edit(true, _, let state) = service.handle(WireRequest(id: 42, body: .openPalette(session: session, context: Self.field)), from: id).body else {
            Issue.record("パレットを開く要求に edit で答えない")
            return
        }
        #expect(!state.isComposing)
        #expect(!sent.value.contains { if case .showPalette = $0 { true } else { false } })
        #expect(service.snapshot.palette == false)
    }

    @Test("R-26: ほかの接続のセッションには，入力メニューからパレットを開けない")
    func opensFromMenuOnlyOwnSession() throws {
        let owner = connect()
        let session = try open(owner)
        let other = connect()
        #expect(service.handle(WireRequest(id: 43, body: .openPalette(session: session, context: Self.field)), from: other).body == .error(code: .unknownSession))
        #expect(shownPanel == nil)
    }

    @Test("R-26: 顔文字に切り替えると，1 行の広いマスの数を添えて送る．四角いマスなら省く")
    func kaomoji() throws {
        let id = connect()
        let session = try open(id)
        let window = connect(isCandidateWindow: true)
        _ = openPalette(session: session, from: id)
        #expect(shownPanel?.cellsPerRow == nil)
        // 開いたときは動くものが無いので送らない
        #expect(shownPanel?.motion == nil)
        #expect(shownPanel?.modes.map(\.kind) == [.emoji, .symbol, .kaomoji, .kanji])
        #expect(service.handle(WireRequest(id: 10, body: .choosePalette(target: .mode(kind: .kaomoji))), from: window).body == .done)
        _ = service.handle(WireRequest(id: 11, body: .wake(session: session, context: Self.field)), from: id)
        let panel = try #require(shownPanel)
        #expect(panel.modes.first { $0.isSelected }?.kind == .kaomoji)
        #expect(panel.motion == WirePaletteMotion(modeFrom: .emoji, content: .next, opensPicker: false, togglesPin: false))
        #expect(panel.columns == UInt32(DefaultSettings.paletteColumns))
        #expect(panel.cellsPerRow == UInt32(DefaultSettings.paletteColumns / DefaultSettings.paletteWideCellSpan))
        #expect(panel.rows.first?.cells.map(\.text) == ["m(_ _)m"])
    }

    @Test("R-26: 漢字に切り替えると索引を送り，索引のマスを押すとその部首の漢字と，音読み・訓読みを添えた説明を送る")
    func kanji() throws {
        let id = connect()
        let session = try open(id)
        let window = connect(isCandidateWindow: true)
        _ = openPalette(session: session, from: id)
        #expect(service.handle(WireRequest(id: 10, body: .choosePalette(target: .mode(kind: .kanji))), from: window).body == .done)
        _ = service.handle(WireRequest(id: 11, body: .wake(session: session, context: Self.field)), from: id)
        let index = try #require(shownPanel)
        #expect(index.modes.first { $0.isSelected }?.kind == .kanji)
        #expect(index.tabs.map(\.section) == ["radicals", "strokeCounts"])
        #expect(index.rows.map { $0.cells.map(\.text) } == [["魚"], ["11", "19"]])
        #expect(index.rows.first?.cells.first?.name == "魚部")
        // 四角いマスなので 1 行のマスの数は省く．索引のマスはピン留めできないことを添える
        #expect(index.cellsPerRow == nil)
        #expect(index.preview?.japaneseName == "魚部")
        #expect(index.preview?.nameSource == "11 画")
        #expect(index.preview?.readings == ["うお", "うおへん"])
        #expect(index.preview?.canPin == false)
        #expect(index.preview?.onReadings == nil)
        #expect(service.handle(WireRequest(id: 12, body: .choosePalette(target: .cell(row: 0, column: 0))), from: window).body == .done)
        _ = service.handle(WireRequest(id: 13, body: .wake(session: session, context: Self.field)), from: id)
        #expect(shownPanel?.motion?.content == .next)
        #expect(service.handle(WireRequest(id: 14, body: .choosePalette(target: .hover(row: 1, column: 0))), from: window).body == .done)
        _ = service.handle(WireRequest(id: 15, body: .wake(session: session, context: Self.field)), from: id)
        let panel = try #require(shownPanel)
        #expect(panel.heading == "魚部　部首内 0 画")
        #expect(panel.rows.map { $0.cells.map(\.text) } == [["魚"], ["鯖"]])
        let preview = try #require(panel.preview)
        #expect(preview.text == "鯖")
        #expect(preview.japaneseName == "魚部 8 画")
        #expect(preview.nameSource == "総画 19 画")
        #expect(preview.onReadings == ["セイ"])
        #expect(preview.kunReadings == ["さば"])
        #expect(preview.codePoints == "U+9BD6")
        // ピン留めできる文字には印を添えない(印を知らない候補ウィンドウにも同じ形で送る)
        #expect(preview.canPin == nil)
    }

    @Test("R-26: セッションを閉じたら，そのセッションが出していたパレットを閉じる")
    func closesWithSession() throws {
        let id = connect()
        let session = try open(id)
        _ = openPalette(session: session, from: id)
        sent.value.removeAll()
        _ = service.handle(WireRequest(id: 20, body: .closeSession(session: session)), from: id)
        #expect(sent.value.contains(.hidePalette))
    }

    @Test("R-26: パレットを渡していないエンジンでは，パレットのキーを受けない")
    func unavailable() throws {
        let plainService = EngineService(
            makeSession: { [settings] in InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: settings) },
            settings: settings, ui: { _ in }, openSettings: { _ in })
        let id = plainService.connect()
        _ = plainService.handle(WireRequest(id: 1, body: .hello(protocolVersion: WireProtocol.version)), from: id)
        guard case .sessionOpened(let session, _) = plainService.handle(WireRequest(id: 2, body: .openSession), from: id).body else {
            Issue.record("セッションを作れない")
            return
        }
        let body = plainService.handle(WireRequest(id: 3, body: .key(session: session, input: WireKeyInput(
            key: .character(text: "e"), modifiers: WireModifiers(shift: false, control: true, alt: true), isKeypad: false), context: Self.field)), from: id).body
        guard case .edit(let handled, _, _) = body else {
            Issue.record("edit で答えない")
            return
        }
        #expect(!handled)
    }
}

@MainActor
@Suite("設定の画面からパレットの記録を消す")
struct EnginePaletteHistoryTests {
    @Test("R-26: 設定の画面の頼みで，パレットで使った文字の記録を消す")
    func resetsHistory() {
        var cleared = 0
        let settings = FakeSettings(DefaultSettings.settings)
        let service = EngineService(
            makeSession: { InputSession(converter: FakeConverter(), lexicon: FakeLexicon(), settings: settings) },
            settings: settings, ui: { _ in }, openSettings: { _ in },
            services: SettingsServices(resetPaletteHistory: { cleared += 1 }))
        let id = service.connect(isSettingsApp: true)
        _ = service.handle(WireRequest(id: 1, body: .hello(protocolVersion: WireProtocol.version)), from: id)
        #expect(service.handle(WireRequest(id: 2, body: .resetPaletteHistory), from: id).body == .done)
        #expect(cleared == 1)
    }
}
