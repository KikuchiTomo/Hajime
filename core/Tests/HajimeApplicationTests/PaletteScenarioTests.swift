import Foundation
import HajimeApplication
import HajimeDomain
import HajimeTestSupport
import Testing

/// 絵文字と記号のパレット(R-26)．キーとマウスの操作から，出すパレットと入れる文字を確かめる
@MainActor
@Suite("絵文字と記号のパレット")
struct PaletteScenarioTests {
    private static func line(_ kind: String, _ category: String, _ text: String, _ name: String, _ nameReading: String, _ english: String,
                             readings: String = "", keywords: String = "", shortcodes: String = "", tones: String = "", source: String = "") -> String {
        [kind, category, text, kind == "emoji" ? "0.6" : "", name, nameReading, english, readings, keywords, shortcodes, tones, source].joined(separator: "\t")
    }

    /// 顔が 7 個(2 行)，人が 3 個，記号が 2 個，顔文字が 5 個
    static let table = [
        line("emoji", "smileys", "😀", "にっこり笑う", "にっこりわらう", "grinning face", readings: "えがお", shortcodes: "grinning"),
        line("emoji", "smileys", "😃", "大きな目で笑う", "おおきなめでわらう", "grinning face with big eyes", readings: "えがお", shortcodes: "smiley"),
        line("emoji", "smileys", "😄", "目も笑う", "めもわらう", "grinning face with smiling eyes", readings: "えがお", shortcodes: "smile"),
        line("emoji", "smileys", "😁", "にやっと笑う", "にやっとわらう", "beaming face", readings: "えがお", shortcodes: "grin"),
        line("emoji", "smileys", "😆", "目を閉じて笑う", "めをとじてわらう", "squinting face", readings: "えがお", shortcodes: "laughing"),
        line("emoji", "smileys", "😅", "冷や汗", "ひやあせ", "grinning face with sweat", readings: "あせ", shortcodes: "sweat_smile"),
        line("emoji", "smileys", "😂", "嬉し泣き", "うれしなき", "face with tears of joy", readings: "わらい", keywords: "joy", shortcodes: "joy"),
        line("emoji", "people", "🙇", "おじぎする人", "おじぎするひと", "person bowing", readings: "おじぎ|ごめんなさい", keywords: "bow", shortcodes: "bow",
             tones: "🙇🏻|🙇🏼|🙇🏽|🙇🏾|🙇🏿"),
        line("emoji", "people", "👍", "サムズアップ", "さむずあっぷ", "thumbs up", readings: "いいね", keywords: "good", shortcodes: "+1|thumbsup",
             tones: "👍🏻|👍🏼|👍🏽|👍🏾|👍🏿"),
        line("emoji", "people", "👋", "手を振る", "てをふる", "waving hand", readings: "ばいばい", shortcodes: "wave", tones: "👋🏻|👋🏼|👋🏽|👋🏾|👋🏿"),
        line("symbol", "arrows", "→", "右向矢印", "みぎむきやじるし", "rightwards arrow", readings: "やじるし|みぎ"),
        line("symbol", "punctuation", "※", "米印", "こめじるし", "reference mark", readings: "こめ"),
        // 顔文字は笑顔が 3 個，悲しみと挨拶が 1 個ずつ．絵文字と同じ読み(えがお・おじぎ)を持たせ，探した結果に混ざらないことを確かめる
        line("kaomoji", "joy", "(^o^)", "にこにこ", "にこにこ", "", readings: "にこにこ|えがお"),
        line("kaomoji", "joy", "(*^^*)", "てれ", "てれ", "", readings: "てれ|にこにこ"),
        line("kaomoji", "joy", "＼(^o^)／", "ばんざい", "ばんざい", "", readings: "ばんざい"),
        line("kaomoji", "sorrow", "(T_T)", "しくしく", "しくしく", "", readings: "しくしく|なみだ"),
        line("kaomoji", "greeting", "m(_ _)m", "ぺこり", "ぺこり", "", readings: "ぺこり|おじぎ"),
    ].joined(separator: "\n")

    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func harness(settings change: (inout Settings) -> Void = { _ in }, usage: FakePaletteUsageStore = FakePaletteUsageStore(),
                         takesToolKeysInDirectMode: Bool = DefaultSettings.takesToolKeysInDirectMode,
                         catalog: FakePaletteCatalog = FakePaletteCatalog(table), showsSelectionInClient: Bool = true) -> Harness {
        var settings = DefaultSettings.settings
        settings.paletteColumns = 6
        settings.paletteRows = 3
        change(&settings)
        let now = start
        return Harness(converter: FakeConverter(["かな": [("仮名", nil)]]), settings: settings,
                       palette: { _ in PaletteServices(catalog: catalog, usage: usage, now: { now }, showsSelectionInClient: showsSelectionInClient) },
                       takesToolKeysInDirectMode: takesToolKeysInDirectMode)
    }

    private func openEmoji(_ harness: Harness) {
        harness.press(.character("e"), [.control, .option])
    }

    private func texts(_ panel: PalettePanel?) -> [[String]] {
        panel?.rows.map { $0.cells.map(\.text) } ?? []
    }

    @Test("R-26: ⌃⌥E で絵文字のパレットを開き，組み立て中の文字は先に確定する")
    func opens() throws {
        let harness = harness()
        harness.type("kana")
        openEmoji(harness)
        let panel = try #require(harness.palette)
        #expect(harness.committed == "かな")
        #expect(panel.modes.first { $0.isSelected }?.kind == .emoji)
        #expect(texts(panel) == [["😀", "😃", "😄", "😁", "😆", "😅"], ["😂"], ["🙇", "👍", "👋"]])
        #expect(panel.rowCount == 3)
        #expect(panel.selection == PalettePanel.Position(row: 0, column: 0))
        #expect(panel.heading == "顔と感情")
        #expect(panel.tabs.map(\.title) == ["顔と感情", "人と体"])
        #expect(panel.preview?.name == "にっこり笑う")
        #expect(panel.preview?.shortcodes == [":grinning:"])
        #expect(panel.preview?.codePoints == ["U+1F600"])
        #expect(panel.showsPreview)
        // 説明を出さない設定なら説明も欄も無い
        let hidden = self.harness { $0.paletteShowsPreview = false }
        openEmoji(hidden)
        #expect(hidden.palette?.preview == nil)
        #expect(hidden.palette?.showsPreview == false)
    }

    /// 説明の名前を確かめる表．1 つの符号位置の絵文字・異体字セレクタの付いた絵文字・国旗の並び・記号
    private static let namedTable = [
        line("emoji", "smileys", "😄", "笑顔", "えがお", "grinning face with smiling eyes", readings: "すまいる|えがお|かお", shortcodes: "smile"),
        line("emoji", "smileys", "☺️", "微笑む顔", "ほほえむかお", "smiling face", readings: "ほほえみ"),
        line("emoji", "flags", "🇯🇵", "旗: 日本", "はた: にほん", "flag: Japan", readings: "にほん|こっき", shortcodes: "jp|flag-jp"),
        line("symbol", "punctuation", "，", "カンマ", "かんま", "comma", readings: "かんま|こんま", source: "cldr"),
        line("symbol", "arrows", "⇒", "右向き二重矢印", "みぎむきにじゅうやじるし", "rightwards double arrow", readings: "みぎむきにじゅうやじるし|やじるし",
             source: "hajime"),
    ].joined(separator: "\n")

    @Test("R-26: 説明は 1 つの符号位置の文字に Unicode の名前を，並びに CLDR の英語の名前を出し，どこで定めた名前かを添える")
    func previewNames() throws {
        let harness = harness(catalog: FakePaletteCatalog(Self.namedTable))
        openEmoji(harness)
        let smile = try #require(harness.palette?.preview)
        #expect(smile.name == "笑顔")
        #expect(smile.nameSource == PaletteStrings.cldrSource)
        #expect(smile.unicodeName == "SMILING FACE WITH OPEN MOUTH AND SMILING EYES")
        #expect(smile.unicodeNameSource == PaletteStrings.unicodeSource)
        // 名前の読みを先にし，同じ読みを重ねない
        #expect(smile.readings == ["えがお", "すまいる", "かお"])
        #expect(smile.shortcodes == [":smile:"])
        #expect(smile.codePoints == ["U+1F604"])
        // 異体字セレクタは数えずに 1 つの符号位置の文字とする．符号位置には異体字セレクタも出す
        harness.press(.right)
        let relaxed = try #require(harness.palette?.preview)
        #expect(relaxed.unicodeName == "WHITE SMILING FACE")
        #expect(relaxed.codePoints == ["U+263A", "U+FE0F"])
        // 国旗の並びには UCD の名前が無いので，CLDR の英語の名前を出す
        harness.press(.right)
        let flag = try #require(harness.palette?.preview)
        #expect(flag.name == "旗: 日本")
        #expect(flag.unicodeName == "flag: Japan")
        #expect(flag.unicodeNameSource == PaletteStrings.cldrSource)
        #expect(flag.codePoints == ["U+1F1EF", "U+1F1F5"])
        // 記号の日本語の名前は，表の「名前の出どころ」の列のとおり CLDR か Hajime IME を示す．カタカナの名前のひらがなは読みに重ねない
        harness.press(.tab, .control)
        let comma = try #require(harness.palette?.preview)
        #expect(comma.name == "カンマ")
        #expect(comma.nameSource == PaletteStrings.cldrSource)
        #expect(comma.unicodeName == "FULLWIDTH COMMA")
        #expect(comma.readings == ["こんま"])
        harness.press(.right)
        let arrow = try #require(harness.palette?.preview)
        #expect(arrow.nameSource == PaletteStrings.hajimeSource)
        #expect(arrow.unicodeName == "RIGHTWARDS DOUBLE ARROW")
        #expect(arrow.readings == ["みぎむきにじゅうやじるし", "やじるし"])
        #expect(arrow.shortcodes == [])
    }

    @Test("R-26: 説明に出す項目を設定で選べ，選んだ項目を描く側に添える")
    func previewFields() throws {
        let shown = harness(catalog: FakePaletteCatalog(Self.namedTable))
        openEmoji(shown)
        #expect(shown.palette?.previewFields == PalettePanel.PreviewFields())
        let hidden = harness(settings: {
            $0.paletteShowsUnicodeName = false
            $0.paletteShowsReadings = false
            $0.paletteShowsShortcodes = false
            $0.paletteShowsCodePoints = false
        }, catalog: FakePaletteCatalog(Self.namedTable))
        openEmoji(hidden)
        let panel = try #require(hidden.palette)
        #expect(panel.previewFields == PalettePanel.PreviewFields(unicodeName: false, readings: false, shortcodes: false, codePoints: false))
        #expect(!panel.previewFields.chips)
        let preview = try #require(panel.preview)
        // 見出しの名前と名前を定めたところは，いつも出す
        #expect(preview.name == "笑顔")
        #expect(preview.nameSource == PaletteStrings.cldrSource)
        #expect(preview.unicodeName == "")
        #expect(preview.unicodeNameSource == nil)
        #expect(preview.readings == [])
        #expect(preview.shortcodes == [])
        #expect(preview.codePoints == [])
    }

    @Test("R-26: ローマ字で打つとかなにして探し，Enter で先頭の文字を入れて閉じる")
    func searchAndInsert() throws {
        let harness = harness()
        openEmoji(harness)
        harness.type("ojigi")
        let panel = try #require(harness.palette)
        #expect(panel.query == "おじぎ")
        #expect(texts(panel).first == ["🙇"])
        #expect(panel.tabs.isEmpty)
        harness.press(.enter)
        #expect(harness.committed == "🙇")
        #expect(harness.palette == nil)
        #expect(harness.lastResult.handled)
    }

    @Test("R-26: 英語の綴りは打ったままを見せ，英語の名前とショートコードで探す")
    func englishQuery() {
        let harness = harness()
        openEmoji(harness)
        harness.type("thumb")
        #expect(harness.palette?.query == "thumb")
        #expect(texts(harness.palette).first?.first == "👍")
    }

    @Test("R-26: 「:bow:」と閉じたショートコードは，そのまま入れる")
    func closedShortcode() {
        let harness = harness()
        openEmoji(harness)
        harness.type(":bow:")
        #expect(harness.committed == "🙇")
        #expect(harness.palette == nil)
    }

    @Test("R-26: パレットを開かずに「:bow:」と打っても，読みに替えて絵文字を確定し，使った記録に残す")
    func inlineShortcode() {
        let usage = FakePaletteUsageStore()
        let harness = harness(usage: usage)
        harness.type(":bow:")
        #expect(harness.committed == "🙇")
        #expect(harness.palette == nil)
        #expect(harness.marked == .empty)
        #expect(usage.usage.score(of: "🙇", at: start) > 0)
        // 既定の肌の色にする
        usage.update { $0.defaultSkinTone = .medium }
        harness.type(":wave:")
        #expect(harness.committed == "🙇👋🏽")
    }

    @Test("R-26: 覚えてほしくない欄では，打ったショートコードの絵文字を使った記録に残さない")
    func inlineShortcodeInPrivateField() {
        let usage = FakePaletteUsageStore()
        let harness = harness(usage: usage)
        harness.context = InputContext(isPrivate: true)
        harness.type(":bow:")
        #expect(harness.committed == "🙇")
        #expect(usage.usage.score(of: "🙇", at: start) == 0)
    }

    @Test("R-26: 変換している候補を確定しながら打ったショートコードも，絵文字にする")
    func inlineShortcodeAfterConversion() {
        let harness = harness()
        harness.type("kana")
        harness.press(.space)
        harness.type(":bow:")
        #expect(harness.committed == "仮名🙇")
        #expect(harness.marked == .empty)
    }

    @Test("R-26: 絵文字にするのは，読みの先頭の「:」から打ったショートコードを「:」で閉じたときだけ")
    func inlineShortcodeOnlyWhenClosed() {
        // 知らないショートコード・途中から始めた「:」・⌫ で打ち直したものは，読みのまま
        for keys in [":bowx:", "kana:bow:", ":Bow:"] {
            let harness = harness()
            harness.type(keys)
            #expect(harness.committed == "", "\(keys)")
            #expect(harness.marked != .empty, "\(keys)")
        }
        let edited = harness()
        edited.type(":bowx")
        edited.press(.backspace)
        edited.type(":")
        #expect(edited.committed == "")
        // パレットを使わない設定なら絵文字にしない
        let off = harness { $0.palette = false }
        off.type(":bow:")
        #expect(off.committed == "")
    }

    @Test("R-26: Esc は探す語を消し，次の Esc で閉じる．⌫ は 1 文字ずつ消す")
    func escapeAndBackspace() {
        let harness = harness()
        openEmoji(harness)
        harness.type("joy")
        harness.press(.backspace)
        // 日本語入力ではかなにして見せる(英語の綴りとしても探す)
        #expect(harness.palette?.query == "じょ")
        harness.press(.escape)
        #expect(harness.palette?.query == "")
        #expect(harness.palette?.rowCount == 3)
        harness.press(.escape)
        #expect(harness.palette == nil)
        #expect(harness.committed == "")
    }

    @Test("R-26: 矢印で動き，見えない行に動いたらスクロールする．Tab で次のまとまりの頭へ")
    func navigation() {
        let harness = harness { $0.paletteRows = 2 }
        openEmoji(harness)
        harness.press(.right)
        harness.press(.down)
        // 2 行目は 1 個しかないので，その行の最後に寄せる
        #expect(harness.palette?.selection == PalettePanel.Position(row: 1, column: 0))
        harness.press(.down)
        #expect(harness.palette?.selection == PalettePanel.Position(row: 2, column: 0))
        #expect(harness.palette?.firstRow == 1)
        #expect(harness.palette?.rows.map(\.index) == [1, 2])
        harness.press(.left)
        #expect(harness.palette?.selection == PalettePanel.Position(row: 1, column: 0))
        // まとまりの途中なら頭へ，頭なら前のまとまりへ
        harness.press(.tab, .shift)
        #expect(harness.palette?.selection == PalettePanel.Position(row: 0, column: 0))
        harness.press(.tab, .shift)
        #expect(harness.palette?.selection == PalettePanel.Position(row: 2, column: 0))
        harness.press(.tab)
        #expect(harness.palette?.selection == PalettePanel.Position(row: 0, column: 0))
        harness.press(.tab)
        #expect(harness.palette?.selection == PalettePanel.Position(row: 2, column: 0))
        #expect(harness.palette?.tabs.first { $0.isSelected }?.title == "人と体")
        harness.press(.end)
        #expect(harness.palette?.selection == PalettePanel.Position(row: 2, column: 2))
    }

    @Test("R-26: ⌃Tab と ⌃⌥K で記号に切り替え，開いている種類のキーで閉じる")
    func switchKind() {
        let harness = harness()
        openEmoji(harness)
        harness.press(.tab, .control)
        #expect(harness.palette?.modes.first { $0.isSelected }?.kind == .symbol)
        #expect(texts(harness.palette) == [["※"], ["→"]])
        harness.press(.character("e"), [.control, .option])
        #expect(harness.palette?.modes.first { $0.isSelected }?.kind == .emoji)
        harness.press(.character("e"), [.control, .option])
        #expect(harness.palette == nil)
        // 次は前に見ていた種類で開く(入力メニューから開くとき)
        harness.press(.character("k"), [.control, .option])
        harness.press(.enter)
        #expect(harness.committed == "※")
    }

    @Test("R-26: ⌃Tab で絵文字・記号・顔文字の順に切り替え，顔文字は広いマスに並べる")
    func kaomoji() throws {
        let harness = harness { $0.paletteRows = 4 }
        openEmoji(harness)
        harness.press(.tab, .control)
        harness.press(.tab, .control)
        let panel = try #require(harness.palette)
        #expect(panel.modes.map(\.kind) == [.emoji, .symbol, .kaomoji, .kanji])
        #expect(panel.modes.first { $0.isSelected }?.kind == .kaomoji)
        // ウィンドウの幅(列の数)は変えず，1 行に 6 / 3 = 2 個の広いマスを並べる
        #expect(panel.columns == 6)
        #expect(panel.cellsPerRow == 2)
        #expect(texts(panel) == [["(^o^)", "(*^^*)"], ["＼(^o^)／"], ["(T_T)"], ["m(_ _)m"]])
        #expect(panel.tabs.map(\.title) == ["笑顔", "悲しみ", "挨拶と動作"])
        #expect(panel.placeholder == "顔文字を検索")
        #expect(panel.preview?.name == "にこにこ")
        // 名前と同じ読みは説明の読みに重ねて出さない
        #expect(panel.preview?.readings == ["えがお"])
        // 符号位置は長いだけなので出さず，Unicode の名前も無い
        #expect(panel.preview?.codePoints == [])
        #expect(panel.preview?.unicodeName == "")
        #expect(panel.preview?.nameSource == nil)
        harness.press(.right)
        harness.press(.down)
        #expect(harness.palette?.selection == PalettePanel.Position(row: 1, column: 0))
        harness.press(.enter)
        #expect(harness.committed == "＼(^o^)／")
        // ⌃Tab で顔文字と漢字を通って絵文字に戻る
        harness.press(.character("e"), [.control, .option])
        harness.press(.tab, .control)
        harness.press(.tab, .control)
        harness.press(.tab, .control)
        #expect(harness.palette?.modes.first { $0.isSelected }?.kind == .kanji)
        harness.press(.tab, .control)
        #expect(harness.palette?.modes.first { $0.isSelected }?.kind == .emoji)
        #expect(harness.palette?.cellsPerRow == 6)
    }

    @Test("R-26: ⌃⌥F で顔文字のパレットを開き，もう一度押すと閉じる")
    func kaomojiKey() {
        let harness = harness()
        harness.press(.character("f"), [.control, .option])
        #expect(harness.palette?.modes.first { $0.isSelected }?.kind == .kaomoji)
        // ほかの種類のキーで切り替え，開いている種類のキーで閉じる
        harness.press(.character("e"), [.control, .option])
        #expect(harness.palette?.modes.first { $0.isSelected }?.kind == .emoji)
        harness.press(.character("f"), [.control, .option])
        harness.press(.character("f"), [.control, .option])
        #expect(harness.palette == nil)
    }

    @Test("R-26: 顔文字は顔文字のパレットでだけ探し，絵文字と記号の結果には混ぜない")
    func kaomojiSearch() {
        let harness = harness()
        openEmoji(harness)
        harness.type("ojigi")
        #expect(texts(harness.palette) == [["🙇"]])
        harness.click(.mode(.kaomoji))
        #expect(texts(harness.palette) == [["m(_ _)m"]])
        harness.press(.enter)
        #expect(harness.committed == "m(_ _)m")
    }

    @Test("R-26: ピン留めとよく使う文字は，マスの形が同じ種類のパレットにだけ出す")
    func kaomojiShortcuts() {
        let usage = FakePaletteUsageStore()
        let harness = harness(usage: usage)
        openEmoji(harness)
        harness.type("thumbsup")
        harness.press(.enter)
        openEmoji(harness)
        harness.click(.mode(.kaomoji))
        harness.type("shikushiku")
        harness.press(.enter)
        #expect(harness.committed == "👍(T_T)")

        openEmoji(harness)
        #expect(texts(harness.palette).first == ["👍"])
        harness.click(.mode(.kaomoji))
        #expect(harness.palette?.tabs.first?.title == "よく使う項目")
        #expect(texts(harness.palette).first == ["(T_T)"])
        // 顔文字をピン留めしても，絵文字のパレットには出さない
        harness.press(.down)
        harness.press(.character("d"), .control)
        #expect(usage.usage.pinned == ["(^o^)"])
        #expect(harness.palette?.tabs.first?.title == "ピン留め")
        harness.click(.mode(.emoji))
        #expect(harness.palette?.tabs.map(\.title).contains("ピン留め") == false)
    }

    @Test("R-26: 選択を動かすと元のマスを添え，種類を切り替えると印と中身を送る動きを添える")
    func motion() throws {
        let harness = harness()
        openEmoji(harness)
        #expect(harness.palette?.motion.isEmpty == true)
        harness.press(.right)
        #expect(harness.palette?.motion == PalettePanel.Motion(selectionFrom: PalettePanel.Position(row: 0, column: 0)))
        harness.click(.hover(PalettePanel.Position(row: 2, column: 0)))
        let hovered = try #require(harness.palette?.motion)
        #expect(hovered.selectionFrom == PalettePanel.Position(row: 0, column: 1))
        // 選んでいるまとまりが変わったので，タブの印も滑らせる
        #expect(hovered.tabFrom == .category(.smileys))
        // 種類を後ろへ切り替えたら中身を左へ送り，前へ戻したら右へ送る．選択の枠は滑らせない
        harness.press(.tab, .control)
        #expect(harness.palette?.motion == PalettePanel.Motion(modeFrom: .emoji, content: .next))
        harness.click(.mode(.emoji))
        #expect(harness.palette?.motion == PalettePanel.Motion(modeFrom: .symbol, content: .previous))
        // 探す語を打ったときは中身を送らない(打つたびに動かさない)
        harness.type("e")
        #expect(harness.palette?.motion.content == nil)
        #expect(harness.palette?.motion.selectionFrom == nil)
    }

    @Test("R-26: まとまりへ飛んだら中身を送り，1 行のスクロールでは送らない．肌の色の帯とピン留めにも動きを添える")
    func motionJumpPickerAndPin() {
        let harness = harness { $0.paletteRows = 1 }
        openEmoji(harness)
        harness.press(.down)
        // 1 行のスクロールでは送らず，選択の枠も滑らせない(スクロールの位置が変わったため)
        #expect(harness.palette?.motion.content == nil)
        #expect(harness.palette?.motion.selectionFrom == nil)
        harness.press(.up)
        harness.press(.tab)
        #expect(harness.palette?.firstRow == 2)
        #expect(harness.palette?.motion.content == .down)
        #expect(harness.palette?.motion.tabFrom == .category(.smileys))
        harness.press(.enter, .option)
        #expect(harness.palette?.motion.opensPicker == true)
        harness.press(.escape)
        harness.press(.character("d"), .control)
        #expect(harness.palette?.motion.togglesPin == true)
    }

    @Test("R-26: 探しているときは，今見ている種類の文字を先に出す")
    func searchPrefersKind() {
        let harness = harness()
        harness.press(.character("k"), [.control, .option])
        harness.type("kome")
        #expect(texts(harness.palette).first?.first == "※")
    }

    @Test("R-26: ⇧Enter は閉じずに続けて入れる．閉じない設定なら Enter でも閉じない")
    func insertAndContinue() {
        let harness = harness()
        openEmoji(harness)
        harness.press(.enter, .shift)
        harness.press(.right)
        harness.press(.enter, .shift)
        #expect(harness.committed == "😀😃")
        #expect(harness.palette != nil)

        let keeps = self.harness { $0.paletteClosesAfterInsert = false }
        openEmoji(keeps)
        keeps.press(.enter)
        #expect(keeps.committed == "😀")
        #expect(keeps.palette != nil)
    }

    @Test("R-26: ⌥Enter で肌の色の帯を開き，選んだ肌の色で入れて，その絵文字の肌の色として覚える")
    func skinTone() throws {
        let usage = FakePaletteUsageStore()
        let harness = harness(usage: usage)
        openEmoji(harness)
        harness.type("ojigi")
        harness.press(.enter, .option)
        let picker = try #require(harness.palette?.skinTonePicker)
        #expect(picker.options == ["🙇", "🙇🏻", "🙇🏼", "🙇🏽", "🙇🏾", "🙇🏿"])
        #expect(picker.selected == 0)
        harness.press(.right)
        harness.press(.right)
        harness.press(.enter)
        #expect(harness.committed == "🙇🏼")
        #expect(usage.usage.skinTone(for: "🙇") == .mediumLight)
        // 次に開いたときは覚えた肌の色で見せて入れる．使った度合いは基本の形に積む
        openEmoji(harness)
        harness.type("ojigi")
        #expect(texts(harness.palette).first == ["🙇🏼"])
        harness.press(.enter)
        #expect(harness.committed == "🙇🏼🙇🏼")
        #expect(usage.usage.score(of: "🙇", at: start) == 2)
    }

    @Test("R-26: 肌の色の帯を出しているあいだは，マウスが下のマスに乗っても選んでいる絵文字を変えない")
    func hoverKeepsSkinTonePicker() throws {
        let harness = harness()
        openEmoji(harness)
        // 人の種類の先頭(🙇)を選ぶ．右隣は 👍
        harness.press(.tab)
        harness.press(.enter, .option)
        #expect(harness.palette?.skinTonePicker != nil)
        let selection = try #require(harness.palette?.selection)
        harness.click(.hover(PalettePanel.Position(row: selection.row, column: selection.column + 1)))
        #expect(harness.palette?.selection == selection)
        harness.click(.skinTone(.dark))
        #expect(harness.committed == "🙇🏿")
    }

    @Test("R-26: 肌の色を変えられない絵文字では帯を開かない．既定の肌の色は足元のボタンで変える")
    func defaultSkinTone() {
        let usage = FakePaletteUsageStore()
        let harness = harness(usage: usage)
        openEmoji(harness)
        harness.press(.enter, .option)
        #expect(harness.palette?.skinTonePicker == nil)
        harness.click(.skinToneButton)
        #expect(harness.palette?.skinTonePicker?.options.first == "👋")
        harness.click(.skinTone(.dark))
        #expect(usage.usage.defaultSkinTone == .dark)
        #expect(harness.palette?.skinTone == .dark)
        harness.press(.tab)
        #expect(texts(harness.palette).last == ["🙇🏿", "👍🏿", "👋🏿"])
    }

    @Test("R-26: よく使う文字の行は開いたときに作り，表の上に出す")
    func frequentRow() {
        let usage = FakePaletteUsageStore()
        let harness = harness(usage: usage)
        openEmoji(harness)
        harness.type("thumbsup")
        harness.press(.enter)
        openEmoji(harness)
        #expect(harness.palette?.tabs.first?.title == "よく使う項目")
        #expect(texts(harness.palette).first == ["👍"])
        #expect(harness.palette?.heading == "よく使う項目")
        // 履歴を残さない設定なら出さない
        let off = self.harness(settings: { $0.paletteRecordsHistory = false }, usage: usage)
        openEmoji(off)
        #expect(off.palette?.tabs.first?.title == "顔と感情")
        // よく使う文字の行の数を 0 にしても出さない
        let none = self.harness(settings: { $0.paletteFrequentRows = 0 }, usage: usage)
        openEmoji(none)
        #expect(none.palette?.tabs.first?.title == "顔と感情")
    }

    @Test("R-26: ⌃D でピン留めし，ピン留めの行を先頭に出す．もう一度押すと外す")
    func pin() {
        let usage = FakePaletteUsageStore()
        let harness = harness(usage: usage)
        openEmoji(harness)
        harness.press(.right)
        harness.press(.character("d"), .control)
        #expect(usage.usage.pinned == ["😃"])
        #expect(harness.palette?.tabs.first?.title == "ピン留め")
        // 選んでいる文字はそのまま，マス目も画面の同じ位置に残す(ピン留めの行は上に足し，スクロールの位置をずらす)
        #expect(harness.palette?.preview?.text == "😃")
        #expect(harness.palette?.preview?.isPinned == true)
        #expect(harness.palette?.firstRow == 1)
        #expect(texts(harness.palette).first == ["😀", "😃", "😄", "😁", "😆", "😅"])
        harness.press(.home)
        #expect(texts(harness.palette).first == ["😃"])
        harness.press(.character("d"), .control)
        #expect(usage.usage.pinned.isEmpty)
    }

    @Test("R-26: マウスで押した文字を入れ，ポインタを置いた文字を選ぶ．タブで飛び，ホイールでスクロールする")
    func pointer() {
        let harness = harness { $0.paletteRows = 2 }
        openEmoji(harness)
        harness.click(.hover(PalettePanel.Position(row: 0, column: 2)))
        #expect(harness.palette?.preview?.text == "😄")
        harness.click(.scroll(5))
        #expect(harness.palette?.firstRow == 1)
        harness.click(.tab(.category(.people)))
        #expect(harness.palette?.selection == PalettePanel.Position(row: 2, column: 0))
        harness.click(.mode(.symbol))
        #expect(harness.palette?.modes.first { $0.isSelected }?.kind == .symbol)
        harness.click(.mode(.emoji))
        harness.click(.cell(PalettePanel.Position(row: 2, column: 1)))
        #expect(harness.committed == "👍")
        #expect(harness.palette == nil)
    }

    @Test("R-26: ホイールで選んでいる行が見えなくなったら，選択の枠を描く位置を渡さない．見える位置へ戻したら渡す")
    func scrollHidesSelection() throws {
        let harness = harness { $0.paletteRows = 1 }
        openEmoji(harness)
        harness.press(.right)
        #expect(harness.palette?.visibleSelection == PalettePanel.Position(row: 0, column: 1))
        harness.click(.scroll(1))
        let scrolled = try #require(harness.palette)
        #expect(scrolled.firstRow == 1)
        #expect(scrolled.selection == PalettePanel.Position(row: 0, column: 1))
        #expect(scrolled.visibleSelection == nil)
        // スクロールしたときは選択の枠を滑らせない
        #expect(scrolled.motion.selectionFrom == nil)
        harness.click(.scroll(-1))
        #expect(harness.palette?.visibleSelection == PalettePanel.Position(row: 0, column: 1))
        // 見えない行を選んだまま矢印で動いたら，選んだ行が見えるまでスクロールする
        harness.click(.scroll(1))
        harness.press(.right)
        #expect(harness.palette?.visibleSelection == PalettePanel.Position(row: 0, column: 2))
    }

    @Test("R-26: ⌘ との組み合わせはパレットを閉じてアプリに渡す．入力先から外れたら閉じる")
    func closesForCommandAndFocus() {
        let harness = harness()
        openEmoji(harness)
        harness.press(.character("v"), .command)
        #expect(harness.palette == nil)
        #expect(!harness.lastResult.handled)
        openEmoji(harness)
        #expect(harness.session.deactivate().contains(.hidePalette))
        #expect(!harness.session.isPaletteOpen)
    }

    private func isShowPalette(_ action: ClientAction) -> Bool {
        if case .showPalette = action { true } else { false }
    }

    private func isSetMarkedText(_ action: ClientAction) -> Bool {
        if case .setMarkedText = action { true } else { false }
    }

    @Test("R-26: 開いているあいだは選んでいる文字を組み立て中の文字として入力先に出し，⌫ と矢印で消さない")
    func holdsSelectionInClient() throws {
        let harness = harness()
        harness.type("kana")
        openEmoji(harness)
        // 打っていた文字を確定し，ウィンドウを出してから，選んでいる文字を出す(ウィンドウを置く場所は出す前の入力位置で決める)
        #expect(harness.committed == "かな")
        #expect(harness.marked == MarkedText([.init("😀", style: .converted)]))
        let opening = harness.lastResult.actions
        let commit = try #require(opening.firstIndex(of: .commit("かな")))
        let show = try #require(opening.firstIndex(where: isShowPalette))
        let mark = try #require(opening.lastIndex(where: isSetMarkedText))
        #expect(commit < show && show < mark)
        // 探す語が空のとき・ローマ字の打ちかけ・かな・見つからない語のどれでも，⌫ と矢印は IME が受け，組み立て中の文字を残す
        for typed in ["", "e", "ega", "k", "ka"] {
            harness.type(typed)
            for key in [KeyEvent.Key.left, .right, .up, .down, .backspace] {
                harness.press(key)
                #expect(harness.lastResult.handled, "\(typed) \(key)")
                #expect(harness.palette != nil, "\(typed) \(key)")
                // ⌫ で探す語が空に戻っても，選んでいる文字が出ている
                #expect(harness.marked != .empty, "\(typed) \(key)")
            }
            harness.press(.escape)
            if harness.palette == nil { openEmoji(harness) }
        }
        // 選択を動かすと，出している文字も替わる
        harness.press(.right)
        #expect(harness.marked.text == "😃")
        harness.click(.hover(PalettePanel.Position(row: 2, column: 1)))
        #expect(harness.marked.text == "👍")
        // 動かないキーでは出し直さない
        harness.press(.up, .shift)
        #expect(harness.lastResult == KeyResult(handled: true))
        // 見つからない語は，探す欄の文字を出す
        harness.type("ka")
        #expect(harness.palette?.selection == nil)
        #expect(harness.marked.text == "か")
        // ⌫ で消した分だけ探す欄と同じに戻る
        harness.press(.backspace)
        #expect(harness.palette?.query == "k")
        #expect(harness.marked.text == texts(harness.palette).first?.first)
    }

    @Test("R-26: 入れると組み立て中の文字を確定で置き換え，入れずに閉じると消す")
    func replacesOrClearsSelectionInClient() {
        let harness = harness()
        openEmoji(harness)
        harness.type("ojigi")
        #expect(harness.marked.text == "🙇")
        // 閉じずに入れたら，確定のあとで選んでいる文字を出し直す
        harness.press(.enter, .shift)
        #expect(harness.lastResult.actions.first == .commit("🙇"))
        #expect(harness.lastResult.actions.last == .setMarkedText(MarkedText([.init("🙇", style: .converted)])))
        // 入れて閉じるときは確定だけ(確定が組み立て中の文字を置き換える)
        harness.press(.enter)
        #expect(harness.lastResult.actions == [.commit("🙇"), .hidePalette])
        // Esc・開いている種類のキー・⌘ との組み合わせ・入力先から外れたときは，入れずに消してから閉じる
        openEmoji(harness)
        harness.press(.escape)
        #expect(harness.lastResult.actions == [.setMarkedText(.empty), .hidePalette])
        openEmoji(harness)
        openEmoji(harness)
        #expect(harness.lastResult.actions == [.setMarkedText(.empty), .hidePalette])
        openEmoji(harness)
        harness.press(.character("v"), .command)
        #expect(harness.lastResult == KeyResult(handled: false, actions: [.setMarkedText(.empty), .hidePalette]))
        openEmoji(harness)
        #expect(harness.session.deactivate() == [.setMarkedText(.empty), .hidePalette])
        // 肌の色の帯では，帯で選んでいる肌の色の文字を出す
        openEmoji(harness)
        harness.type("ojigi")
        harness.press(.enter, .option)
        harness.press(.right)
        #expect(harness.marked.text == "🙇🏻")
    }

    @Test("R-26: 入力先に出さない作り(Windows)では，組み立て中の文字に触れない")
    func leavesClientUntouched() {
        let harness = harness(showsSelectionInClient: false)
        openEmoji(harness)
        var actions = harness.lastResult.actions
        for key in [KeyEvent.Key.character("k"), .right, .backspace, .down, .enter] {
            harness.press(key)
            actions += harness.lastResult.actions
            #expect(harness.lastResult.handled)
        }
        #expect(!actions.contains(where: isSetMarkedText))
        #expect(harness.marked == .empty)
    }

    @Test("R-26: 英数入力では探す欄に打ったままを見せる．かなにした読みでも探す")
    func directMode() {
        let harness = harness(takesToolKeysInDirectMode: true)
        harness.press(.eisu)
        openEmoji(harness)
        harness.type("ojigi")
        #expect(harness.palette?.query == "ojigi")
        #expect(texts(harness.palette).first?.first == "🙇")
    }

    @Test("R-26: パレットを開いたまま英数と日本語を切り替えると，探す欄の見せ方もすぐに変わる")
    func switchesModeWhileOpen() {
        let harness = harness()
        openEmoji(harness)
        harness.type("ojigi")
        #expect(harness.palette?.query == "おじぎ")
        harness.press(.eisu)
        #expect(harness.palette?.query == "ojigi")
        harness.press(.kana)
        #expect(harness.palette?.query == "おじぎ")
    }

    @Test("R-26: パレットを使わない設定か，アプリがパレットを描けないときは，キーを受けずにアプリに渡す")
    func unavailable() {
        let off = harness { $0.palette = false }
        openEmoji(off)
        #expect(off.palette == nil)
        #expect(!off.lastResult.handled)
        let unsupported = Harness()
        unsupported.press(.character("e"), [.control, .option])
        #expect(!unsupported.lastResult.handled)
        #expect(unsupported.session.openPalette().isEmpty)
    }

    @Test("R-26: 表を読み込んでいるあいだは知らせを出し，見つからなければそう知らせる")
    func messages() {
        let catalog = FakePaletteCatalog(Self.table)
        catalog.index = nil
        let loading = harness(catalog: catalog)
        openEmoji(loading)
        #expect(loading.palette?.message == PaletteStrings.loading)
        let harness = harness()
        openEmoji(harness)
        harness.type("zzzz")
        #expect(harness.palette?.message == PaletteStrings.notFound)
        harness.press(.enter)
        #expect(harness.committed == "")
    }

    @Test("R-26: 探して選んだ文字は，次に同じ語で探したときに先に出す．履歴を残さない設定なら並びを変えない")
    func learnsChoice() {
        let usage = FakePaletteUsageStore()
        let harness = harness(usage: usage)
        openEmoji(harness)
        harness.type("ega")
        #expect(texts(harness.palette).first?.first == "😀")
        harness.press(.right)
        harness.press(.enter)
        #expect(harness.committed == "😃")
        openEmoji(harness)
        harness.type("ega")
        #expect(texts(harness.palette).first?.first == "😃")
        #expect(usage.usage.lastKind == .emoji)

        let off = self.harness(settings: { $0.paletteRecordsHistory = false }, usage: usage)
        openEmoji(off)
        off.type("ega")
        #expect(texts(off.palette).first?.first == "😀")
    }
}
