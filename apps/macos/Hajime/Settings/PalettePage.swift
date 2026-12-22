import AppKit
import HajimeApplication
import HajimeDomain
import SwiftUI

/// 絵文字と記号のパレット(R-26)．使うか・開くキー・入れたあとの動き・使った文字の記録と，ウィンドウの見た目(列数・行数・マスの大きさ・
/// 説明と説明に出す項目・よく使う文字の行数)を決める．見た目はテーマに合わせた見本をその場で描く
struct PalettePage: View {
    @ObservedObject var model: SettingsModel
    /// 開くキーを変えるときにキー設定のページへ移る(設定の画面の外で描くときは無い)
    @Environment(SettingsNavigation.self) private var navigation: SettingsNavigation?
    /// 動かしているあいだのマスの大きさ．手を離したときに保存し，1 段ごとに設定のファイルを書き直さない
    @State private var cellSize: Double?
    /// 動かしているあいだの倍率．マスの大きさと同じく，手を離したときに保存する
    @State private var scale: Double?
    /// 使った文字の記録を消してよいかを尋ねているか
    @State private var confirmingClear = false

    var body: some View {
        Form {
            Section {
                PaletteSample(model: model, cellSize: cellSize, scale: scale)
                    .padding(DesignTokens.Size.Settings.previewPadding)
                    .frame(maxWidth: .infinity)
            }
            Section(heading: UIStrings.Arrange.paletteSection) {
                ResettableToggle(model: model, title: UIStrings.Arrange.paletteEnabled, keyPath: \.palette, name: UIStrings.Palette.enabled)
                ResettableToggle(model: model, title: UIStrings.Features.handwriting, keyPath: \.handwriting)
                ResettableToggle(model: model, title: UIStrings.Palette.closesAfterInsert, keyPath: \.paletteClosesAfterInsert)
                    .disabled(model, unless: \.palette)
                // 記録を消すボタンが無ければ 1 項目だけになるので，節に分けない
                if model.clearPaletteHistory == nil {
                    ResettableToggle(model: model, title: UIStrings.Palette.recordsHistory, keyPath: \.paletteRecordsHistory)
                        .disabled(model, unless: \.palette)
                }
            }
            if let clear = model.clearPaletteHistory {
                Section(heading: UIStrings.Arrange.paletteHistory) {
                    Group {
                        ResettableToggle(model: model, title: UIStrings.Arrange.paletteRecordsHistory, keyPath: \.paletteRecordsHistory, name: UIStrings.Palette.recordsHistory)
                        Button(UIStrings.Arrange.paletteClearHistory) { confirmingClear = true }
                            .accessibilityLabel(UIStrings.Palette.clearHistory)
                            .confirmationDialog(UIStrings.Palette.clearHistoryQuestion, isPresented: $confirmingClear) {
                                Button(UIStrings.Palette.clearHistory, role: .destructive) { clear() }
                            } message: {
                                Text(UIStrings.Palette.clearHistoryNote)
                            }
                    }
                    .disabled(model, unless: \.palette)
                }
            }
            Section(heading: UIStrings.Arrange.paletteKeys) {
                Group {
                    PaletteKeyRow(model: model, title: UIStrings.Arrange.paletteEmojiKey, name: UIStrings.Palette.emojiKey, command: .emojiPalette)
                    PaletteKeyRow(model: model, title: UIStrings.Arrange.paletteSymbolKey, name: UIStrings.Palette.symbolKey, command: .symbolPalette)
                    PaletteKeyRow(model: model, title: UIStrings.Arrange.paletteKaomojiKey, name: UIStrings.Palette.kaomojiKey, command: .kaomojiPalette)
                    PaletteKeyRow(model: model, title: UIStrings.Arrange.paletteKanjiKey, name: UIStrings.Palette.kanjiKey, command: .kanjiPalette)
                    if let navigation {
                        Button(UIStrings.Palette.openKeys) { navigation.page = .keys }
                    }
                }
                .disabled(model, unless: \.palette)
            }
            BuiltLater(stage: 1) {
                Section(heading: UIStrings.Palette.look) {
                    ResettableStepper(model: model, title: UIStrings.Palette.columns, keyPath: \.paletteColumns, range: DefaultSettings.paletteColumnsRange)
                    ResettableStepper(model: model, title: UIStrings.Palette.rows, keyPath: \.paletteRows, range: DefaultSettings.paletteRowsRange)
                    ResettableRow(model: model, keyPath: \.paletteScale) {
                        LabeledContent(UIStrings.Palette.scaleValue(Int(((scale ?? model.settings.paletteScale) * 100).rounded()))) {
                            Slider(value: Binding(get: { scale ?? model.settings.paletteScale }, set: { scale = $0 }),
                                   in: DefaultSettings.paletteScaleRange, step: DefaultSettings.paletteScaleStep) { isEditing in
                                guard !isEditing, let value = scale else { return }
                                model.update { $0.paletteScale = value }
                                scale = nil
                            }
                        }
                    }
                    ResettableToggle(model: model, title: UIStrings.Palette.showsPreview, keyPath: \.paletteShowsPreview)
                    DetailsRows(model: model, details: .palette, changes: [SettingsChange(\.paletteCellSize), SettingsChange(\.paletteFrequentRows), SettingsChange(\.paletteShowsUnicodeName),
                                                                              SettingsChange(\.paletteShowsReadings), SettingsChange(\.paletteShowsShortcodes), SettingsChange(\.paletteShowsCodePoints)]) {
                        ResettableRow(model: model, keyPath: \.paletteCellSize) {
                            LabeledContent(UIStrings.Palette.cellSizeValue(Int(cellSize ?? model.settings.paletteCellSize))) {
                                Slider(value: Binding(get: { cellSize ?? model.settings.paletteCellSize }, set: { cellSize = $0 }),
                                       in: DefaultSettings.paletteCellSizeRange, step: DefaultSettings.paletteCellSizeStep) { isEditing in
                                    guard !isEditing, let value = cellSize else { return }
                                    model.update { $0.paletteCellSize = value }
                                    cellSize = nil
                                }
                            }
                        }
                        ResettableStepper(model: model, title: UIStrings.Palette.frequentRows, keyPath: \.paletteFrequentRows, range: DefaultSettings.paletteFrequentRowsRange)
                            .disabled(model, unless: \.paletteRecordsHistory)
                        Group {
                            ResettableToggle(model: model, title: UIStrings.Arrange.paletteUnicodeName, keyPath: \.paletteShowsUnicodeName, name: UIStrings.Palette.showsUnicodeName)
                            ResettableToggle(model: model, title: UIStrings.Palette.showsReadings, keyPath: \.paletteShowsReadings)
                            ResettableToggle(model: model, title: UIStrings.Palette.showsShortcodes, keyPath: \.paletteShowsShortcodes)
                            ResettableToggle(model: model, title: UIStrings.Palette.showsCodePoints, keyPath: \.paletteShowsCodePoints)
                        }
                        .disabled(model, unless: \.paletteShowsPreview)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

}

/// パレットを開くキーの行．コマンドに割り当てたキーをキー設定の表から引く．割り当てていなければ「なし」
private struct PaletteKeyRow: View {
    @ObservedObject var model: SettingsModel
    let title: String
    /// 読み上げの名前(ResettableStepper と同じ)
    let name: String
    let command: KeymapCommand

    var body: some View {
        let strokes = model.settings.keymap.strokes(for: command, in: .idle)
        let keys = strokes.isEmpty ? UIStrings.Palette.noKey : strokes.map(UIStrings.Keys.name(of:)).joined(separator: "、")
        LabeledContent(title, value: keys)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(name)
            .accessibilityValue(keys)
    }
}

/// 設定のとおりの列数・行数・説明の項目で並べたパレットの見本．見本にかかわる項目はこの部品が読む
private struct PaletteSample: View {
    @ObservedObject var model: SettingsModel
    /// マスの大きさと倍率を動かしているあいだの値(無ければ設定の値)
    let cellSize: Double?
    let scale: Double?

    var body: some View {
        let settings = model.settings
        let panel = SamplePalettes.preview(columns: settings.paletteColumns, rows: settings.paletteRows,
                                           frequentRows: settings.paletteRecordsHistory ? settings.paletteFrequentRows : 0,
                                           showsPreview: settings.paletteShowsPreview,
                                           previewFields: PalettePanel.PreviewFields(unicodeName: settings.paletteShowsUnicodeName, readings: settings.paletteShowsReadings,
                                                                                     shortcodes: settings.paletteShowsShortcodes, codePoints: settings.paletteShowsCodePoints))
        PalettePreview(choice: ThemeChoice(settings), panel: panel, cellSize: cellSize ?? settings.paletteCellSize, scale: scale ?? settings.paletteScale)
    }
}

/// 設定のとおりの列数・行数・マスの大きさで，パレットの見本をテーマに合わせて描く．欄より広いときは見本ごと縮める
struct PalettePreview: NSViewRepresentable {
    let choice: ThemeChoice
    let panel: PalettePanel
    let cellSize: Double
    let scale: Double

    func makeNSView(context: Context) -> ScaledPalette {
        ScaledPalette()
    }

    func updateNSView(_ view: ScaledPalette, context: Context) {
        view.palette.theme = ResolvedTheme.resolve(choice, appearance: view.effectiveAppearance)
        view.palette.cellSize = CGFloat(cellSize)
        view.palette.scale = CGFloat(scale)
        view.palette.panel = panel
        view.natural = view.palette.fittingSize(for: panel)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: ScaledPalette, context: Context) -> CGSize? {
        view.palette.cellSize = CGFloat(cellSize)
        view.palette.scale = CGFloat(scale)
        let natural = view.palette.fittingSize(for: panel)
        guard natural.width > 0 else { return natural }
        let width = min(natural.width, proposal.width ?? natural.width)
        return CGSize(width: width, height: (natural.height * width / natural.width).rounded(.up))
    }

    /// パレットを描いた大きさのまま持ち，枠が狭ければ座標の比(bounds)で縮めて描く
    @MainActor
    final class ScaledPalette: NSView {
        let palette: PaletteView = {
            let view = PaletteView()
            view.fillsSurface = true
            return view
        }()
        var natural: NSSize = .zero {
            didSet { if natural != oldValue { updateScale() } }
        }

        override var isFlipped: Bool { true }

        init() {
            super.init(frame: .zero)
            addSubview(palette)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) は使わない") }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            updateScale()
        }

        private func updateScale() {
            palette.frame = NSRect(origin: .zero, size: natural)
            guard natural.width > 0, frame.width > 0 else { return }
            let scale = min(1, frame.width / natural.width)
            setBoundsSize(NSSize(width: frame.width / scale, height: frame.height / scale))
            palette.needsDisplay = true
        }
    }
}
