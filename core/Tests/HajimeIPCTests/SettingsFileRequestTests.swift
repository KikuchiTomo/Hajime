import Foundation
import HajimeApplication
import HajimeDomain
import HajimeIPC
import HajimeTestSupport
import Testing

@MainActor
@Suite("設定の画面から頼まれる同期とファイルの読み書き(R-15・R-16)")
struct SettingsFileRequestTests {
    @MainActor
    final class FakeSync: SyncControlling {
        var state = SyncState()
        var syncCount = 0
        var status: SyncStatus { SyncStatus(state: state, problem: nil, isSyncing: false) }
        func chooseFolder(path: String) throws {
            guard path.hasPrefix("/") else { throw SettingsFileFailure.invalidPath }
            state.isEnabled = true
            state.folderPath = path
            state.folderName = "同期"
        }
        func setEnabled(_ enabled: Bool) throws { state.isEnabled = enabled }
        func setScope(_ scope: SyncScope, for group: SyncGroup) throws { state.scopes[group] = scope }
        func setLocal(_ isLocal: Bool, field: String) throws {
            if isLocal { state.localFields.insert(field) } else { state.localFields.remove(field) }
        }
        func syncNow() { syncCount += 1 }
    }

    @MainActor
    final class FakeFiles: SettingsFileHandling {
        var calls: [String] = []
        var previewRows: [ImportPreview.Row] = []
        /// 取り込みを止めておく(同時に頼まれたときを確かめる)
        var gate: CheckedContinuation<Void, Never>?
        var holds = false
        private var gateWaiter: CheckedContinuation<Void, Never>?

        /// 取り込みが始まって止まるまで待つ
        func waitUntilHeld() async {
            guard gate == nil else { return }
            await withCheckedContinuation { gateWaiter = $0 }
        }

        func importDictionary(from path: String, replacing id: String?) async throws(SettingsFileFailure) -> ImportedDictionary {
            calls.append("importDictionary \(path) \(id ?? "-")")
            if holds {
                await withCheckedContinuation {
                    gate = $0
                    gateWaiter?.resume()
                    gateWaiter = nil
                }
            }
            guard path.hasSuffix(".txt") else { throw .unreadable }
            return ImportedDictionary(id: "6F1C2B0A-3D4E-4F50-8A9B-0C1D2E3F4A5B", name: "電気", wordCount: 3)
        }
        func removeDictionary(id: String) throws(SettingsFileFailure) { calls.append("removeDictionary \(id)") }
        func importAssociationDictionary(from path: String, replacing id: String?) async throws(SettingsFileFailure) -> AssociationDictionary {
            calls.append("importAssociationDictionary \(path) \(id ?? "-")")
            return AssociationDictionary(id: "a", name: "related", groupCount: 12)
        }
        func removeAssociationDictionary(id: String) throws(SettingsFileFailure) { calls.append("removeAssociationDictionary \(id)") }
        func importUserDictionary(from path: String) async throws(SettingsFileFailure) -> (added: Int, skipped: Int) {
            calls.append("importUserDictionary \(path)")
            return (4, 2)
        }
        func previewImport(_ kind: ImportPreview.Kind, from path: String) async throws(SettingsFileFailure) -> ImportPreview {
            calls.append("previewImport \(kind.rawValue) \(path)")
            return ImportPreview(kind: kind, format: .tabSeparated, columns: [.reading, .word], rows: previewRows, importable: 3, defaulted: 1, unreadable: 2)
        }
        func exportUserDictionary(to path: String) async throws(SettingsFileFailure) { calls.append("exportUserDictionary \(path)") }
        func exportSettings(to path: String) async throws(SettingsFileFailure) { calls.append("exportSettings \(path)") }
        func importSettings(from path: String) async throws(SettingsFileFailure) { calls.append("importSettings \(path)") }
        func importProfileRules(from path: String) async throws(SettingsFileFailure) -> (added: Int, skipped: Int) {
            calls.append("importProfileRules \(path)")
            return (2, 1)
        }
        func exportProfileRules(to path: String) async throws(SettingsFileFailure) { calls.append("exportProfileRules \(path)") }
        func importRuleList(_ list: RuleList, from path: String) async throws(SettingsFileFailure) -> (added: Int, skipped: Int, note: String) {
            calls.append("importRuleList \(list.rawValue) \(path)")
            return (5, 0, "")
        }
        func exportRuleList(_ list: RuleList, to path: String) async throws(SettingsFileFailure) {
            calls.append("exportRuleList \(list.rawValue) \(path)")
        }
        func readKeymapFile(from path: String) async throws(SettingsFileFailure) -> KeymapFile {
            calls.append("readKeymapFile \(path)")
            var file = KeymapFile(format: .mozc)
            file.entries = [KeymapEntry(.composing, KeyStroke(.enter), .commit)]
            file.skipped = [KeymapFile.Skipped(line: 5, text: "Composition\tON\tIMEOn", reason: .unsupportedKey)]
            return file
        }
        func exportKeymap(to path: String) async throws(SettingsFileFailure) { calls.append("exportKeymap \(path)") }
    }

    private let sync = FakeSync()
    private let files = FakeFiles()
    private let service: EngineService

    init() {
        let settings = FakeSettings(DefaultSettings.settings)
        let converter = FakeConverter([:])
        service = EngineService(
            makeSession: { InputSession(converter: converter, lexicon: FakeLexicon(), settings: settings) },
            settings: settings, ui: { _ in }, openSettings: { _ in }, sync: sync, files: files
        )
    }

    private func greeted() -> EngineService.ConnectionID {
        let id = service.connect(isSettingsApp: true)
        _ = service.handle(WireRequest(id: 1, body: .hello(protocolVersion: WireProtocol.version)), from: id)
        return id
    }

    private func answer(_ body: WireRequestBody, from id: EngineService.ConnectionID) async -> WireResponseBody {
        switch service.reply(to: WireRequest(id: 7, body: body), from: id) {
        case .now(let response): response.body
        case .later(let work): await work().body
        }
    }

    @Test("同期の様子にまとまりごとの範囲と項目の名前を入れて返す")
    func readSync() async {
        let id = greeted()
        guard case .syncStatus(let status) = await answer(.readSync, from: id) else {
            Issue.record("同期の様子が返らない")
            return
        }
        #expect(!status.isEnabled)
        #expect(status.groups.count == SyncGroup.syncableCases.count)
        #expect(status.groups.first { $0.group == "appearance" }?.scope == "local")
        #expect(status.groups.first { $0.group == "dictionary" }?.fields == ["userDictionary", "englishTerms", "termDictionary", "termFields"])
    }

    @Test("フォルダ・範囲・項目ごとの指定を変え，変えたあとの様子を返す")
    func changeSync() async {
        let id = greeted()
        guard case .syncStatus(let status) = await answer(.setSyncFolder(path: "/Users/a/Dropbox"), from: id) else {
            Issue.record("同期の様子が返らない")
            return
        }
        #expect(status.isEnabled && status.folderPath == "/Users/a/Dropbox")
        #expect(await answer(.setSyncFolder(path: "relative"), from: id) == .fileFailed(reason: .invalidPath))
        _ = await answer(.setSyncScope(group: "appearance", scope: "synced"), from: id)
        #expect(sync.state.scopes[.appearance] == .synced)
        _ = await answer(.setSyncLocalField(field: "theme", isLocal: true), from: id)
        #expect(sync.state.localFields == ["theme"])
        _ = await answer(.syncNow, from: id)
        #expect(sync.syncCount == 1)
    }

    @Test("知らないまとまり・範囲・項目は malformed")
    func rejectsUnknownNames() async {
        let id = greeted()
        #expect(await answer(.setSyncScope(group: "nothing", scope: "synced"), from: id) == .error(code: .malformed))
        #expect(await answer(.setSyncScope(group: "input", scope: "everywhere"), from: id) == .error(code: .malformed))
        #expect(await answer(.setSyncLocalField(field: "../secret", isLocal: true), from: id) == .error(code: .malformed))
    }

    @Test("ファイルの読み書きを頼み，結果を返す")
    func fileRequests() async {
        let id = greeted()
        #expect(await answer(.importDictionary(path: "/d/電気.txt", replacing: nil), from: id)
            == .dictionaryImported(dictionary: WireImportedDictionaryInfo(id: "6F1C2B0A-3D4E-4F50-8A9B-0C1D2E3F4A5B", name: "電気", wordCount: 3)))
        #expect(await answer(.importDictionary(path: "/d/壊れた.bin", replacing: nil), from: id) == .fileFailed(reason: .unreadable))
        #expect(await answer(.importAssociationDictionary(path: "/d/related.txt", replacing: nil), from: id)
            == .associationImported(dictionary: WireAssociationDictionaryInfo(id: "a", name: "related", groupCount: 12)))
        #expect(await answer(.removeAssociationDictionary(id: "a"), from: id) == .done)
        #expect(await answer(.importProfileRules(path: "/d/rules.csv"), from: id) == .imported(added: 2, skipped: 1, note: nil))
        #expect(await answer(.importRuleList(list: .symbolReadings, path: "/d/s.tsv"), from: id) == .imported(added: 5, skipped: 0, note: nil))
        #expect(await answer(.exportRuleList(list: .romaji, path: "/d/r.tsv"), from: id) == .done)
        #expect(await answer(.exportSettings(path: "/d/s.json"), from: id) == .done)
        #expect(await answer(.importSettings(path: "/d/s.json"), from: id) == .done)
        #expect(await answer(.exportProfileRules(path: "/d/r.csv"), from: id) == .done)
        #expect(await answer(.removeDictionary(id: "x"), from: id) == .done)
        #expect(await answer(.importUserDictionary(path: "/d/u.txt"), from: id) == .imported(added: 4, skipped: 2, note: nil))
        #expect(await answer(.exportUserDictionary(path: "/d/u.txt"), from: id) == .done)
        #expect(files.calls.contains("importRuleList symbolReadings /d/s.tsv"))
        #expect(files.calls.contains("exportRuleList romaji /d/r.tsv"))
        #expect(await answer(.importRuleList(list: .englishTerms, path: "/d/e.txt"), from: id) == .imported(added: 5, skipped: 0, note: nil))
        #expect(files.calls.contains("importRuleList englishTerms /d/e.txt"))
        #expect(await answer(.importRuleList(list: .romajiTable, path: "/d/t.tsv"), from: id) == .imported(added: 5, skipped: 0, note: nil))
        #expect(files.calls.contains("importRuleList romajiTable /d/t.tsv"))
        #expect(await answer(.exportKeymap(path: "/d/k.tsv"), from: id) == .done)
        guard case .keymapFile(let file) = await answer(.readKeymapFile(path: "/d/k.tsv"), from: id) else {
            Issue.record("キー設定のファイルの答えが違う")
            return
        }
        #expect(file.format == "mozc")
        #expect(file.accepted == 1)
        #expect(file.skipped == [WireKeymapSkippedRow(line: 5, text: "Composition\tON\tIMEOn", reason: "unsupportedKey")])
        #expect(file.values.contains("\"keymap\""))
    }

    @Test("見せる行が多くて 1 回のメッセージに収まらないときは，読めない行を残して収まるまで減らす．ファイル全体の行の数は変えない")
    func largeImportPreview() async throws {
        let id = greeted()
        let cell = String(repeating: "あ", count: DefaultSettings.maximumImportPreviewCellLength)
        files.previewRows = (1...DefaultSettings.maximumImportPreviewRows).map {
            ImportPreview.Row(line: $0, cells: [cell, cell], status: $0 % 100 == 0 ? .unreadable : .ok)
        }
        let body = await answer(.previewImport(kind: .userDictionary, path: "/d/u.tsv"), from: id)
        guard case .importPreview(let preview) = body else {
            Issue.record("中身が返らない")
            return
        }
        #expect(try JSONEncoder().encode(WireResponse(id: 1, body: body)).count <= WireProtocol.maximumMessageBytes)
        #expect(preview.rows.filter { $0.status == .unreadable }.count == DefaultSettings.maximumImportPreviewRows / 100)
        #expect(preview.rows.contains { $0.status == .ok })
        #expect(preview.rows.map(\.line) == preview.rows.map(\.line).sorted())
        #expect((preview.importable, preview.defaulted, preview.unreadable) == (3, 1, 2))
    }

    @Test("挨拶の前のファイルの要求は断り，読み書きはしない")
    func requiresGreeting() async {
        let id = service.connect()
        #expect(await answer(.exportSettings(path: "/d/s.json"), from: id) == .error(code: .unsupportedVersion))
        #expect(files.calls.isEmpty)
    }

    @Test("入力先のアプリや候補ウィンドウからの接続では，渡されたパスのファイルを読み書きせず，同期も変えない", arguments: [false, true])
    func onlyForSettingsApp(isCandidateWindow: Bool) async {
        let id = service.connect(isCandidateWindow: isCandidateWindow)
        _ = service.handle(WireRequest(id: 1, body: .hello(protocolVersion: WireProtocol.version)), from: id)
        for body in [WireRequestBody.exportSettings(path: "/d/s.json"), .importSettings(path: "/d/s.json"), .importDictionary(path: "/d/a.txt", replacing: nil),
                     .exportUserDictionary(path: "/d/u.tsv"), .previewImport(kind: .userDictionary, path: "/d/u.tsv"), .readSync, .setSyncFolder(path: "/d"), .syncNow] {
            guard case .now(let response) = service.reply(to: WireRequest(id: 7, body: body), from: id) else {
                Issue.record("設定の画面でない接続に，ファイルの仕事を始めている")
                continue
            }
            #expect(response.body == .error(code: .malformed))
        }
        #expect(files.calls.isEmpty)
    }

    @Test("ファイルの読み書きは同時に 1 つだけ．動いているあいだに頼まれたら busy")
    func oneAtATime() async {
        let id = greeted()
        files.holds = true
        guard case .later(let first) = service.reply(to: WireRequest(id: 1, body: .importDictionary(path: "/d/a.txt", replacing: nil)), from: id) else {
            Issue.record("時間のかかる仕事にならない")
            return
        }
        let running = Task { await first() }
        await files.waitUntilHeld()
        #expect(await answer(.exportSettings(path: "/d/s.json"), from: id) == .fileFailed(reason: .busy))
        // 入力の要求は待たずに答える
        #expect(await answer(.readSync, from: id) != .fileFailed(reason: .busy))
        files.gate?.resume()
        _ = await running.value
        files.holds = false
        #expect(await answer(.exportSettings(path: "/d/s.json"), from: id) == .done)
    }

    @Test("記号の一覧は既定の決まりに利用者の決まりを重ね，1 回のメッセージに収まる")
    func symbolItems() async throws {
        let id = greeted()
        let body = await answer(.readSymbolItems(kind: .reading), from: id)
        guard case .symbolItems(let readings) = body else {
            Issue.record("記号の一覧が返らない")
            return
        }
        #expect(readings.contains { $0.input == "やじるし" && $0.output.hasPrefix("→ ← ↑ ↓") && $0.origin == .standard })
        #expect(readings.count == SymbolDictionary.defaultEntries.count)
        let encoded = try JSONEncoder().encode(WireResponse(id: 1, body: body))
        #expect(encoded.count < WireProtocol.maximumMessageBytes)
    }

    @Test("カスタムテーマの読みにくい組み合わせとコントラスト比を返す．読めないテーマは malformed")
    func customThemeReport() async throws {
        let id = greeted()
        let theme = CustomTheme(id: "t", name: "夕焼け", base: .automatic, surface: HexColor("#FFFFFF")!, text: HexColor("#000000")!,
                                textMuted: HexColor("#EEEEEE")!, selection: HexColor("#0000FF")!, selectionText: HexColor("#FFFFFF")!,
                                correction: HexColor("#FF0000")!, line: HexColor("#CCCCCC")!)
        let text = String(decoding: try JSONEncoder().encode(theme), as: UTF8.self)
        guard case .themeReport(let issues) = await answer(.checkCustomTheme(theme: text), from: id) else {
            Issue.record("読みやすさが返らない")
            return
        }
        // 説明の文字は，色を決めていないので補助の文字と同じ
        #expect(issues.map(\.pair) == [.textDetail, .textMuted])
        #expect(issues.first.map { $0.ratio < $0.minimum } == true)
        #expect(await answer(.checkCustomTheme(theme: "{}"), from: id) == .error(code: .malformed))
    }

    @Test("記号の決まりを書き換え・無効にし，消すと既定に戻る")
    func symbolRuleEditing() async throws {
        let id = greeted()
        let saved = await answer(.saveSymbolRule(kind: .sequence, input: "->", output: "⇒", isEnabled: true, replacing: nil), from: id)
        #expect(saved == .symbolSaved(result: .saved))
        let added = await answer(.saveSymbolRule(kind: .sequence, input: "=>>", output: "⇛", isEnabled: false, replacing: nil), from: id)
        #expect(added == .symbolSaved(result: .saved))
        guard case .symbolItems(let items) = await answer(.readSymbolItems(kind: .sequence), from: id) else {
            Issue.record("記号の一覧が返らない")
            return
        }
        #expect(items.first { $0.input == "->" } == WireSymbolItem(input: "->", output: "⇒", isEnabled: true, origin: .changed))
        #expect(items.last == WireSymbolItem(input: "=>>", output: "⇛", isEnabled: false, origin: .added))
        let invalid = await answer(.saveSymbolRule(kind: .sequence, input: "", output: "⇒", isEnabled: true, replacing: nil), from: id)
        #expect(invalid == .symbolSaved(result: .invalid))
        #expect(await answer(.removeSymbolRules(kind: .sequence, inputs: ["->", "=>>"]), from: id) == .done)
        guard case .symbolItems(let restored) = await answer(.readSymbolItems(kind: .sequence), from: id) else {
            Issue.record("記号の一覧が返らない")
            return
        }
        #expect(restored.first { $0.input == "->" } == WireSymbolItem(input: "->", output: "→", isEnabled: true, origin: .standard))
        #expect(!restored.contains { $0.input == "=>>" })
    }
}
