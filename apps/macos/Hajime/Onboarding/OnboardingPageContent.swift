import AppKit
import HajimeApplication
import HajimeDomain
import SwiftUI

private typealias Space = DesignTokens.Size.Space
private typealias Part = DesignTokens.Size.Part
private typealias Size = DesignTokens.Size.Onboarding
private typealias Shade = DesignTokens.Opacity.Onboarding

/// ページごとの選択肢．置く文字は設定の名前とボタンだけにする
struct OnboardingPageContent: View {
    @ObservedObject var model: OnboardingModel

    private var guide: OnboardingGuide { model.guide }
    private var page: OnboardingGuide.Page { model.page }
    /// すぐ見せる設定．page.cards なら，先頭の設定の選択肢をカードで並べる
    private var names: [String] { page.set ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: Size.cardGap) {
            if page.kind == .welcome {
                ForEach(Array(guide.overview.enumerated()), id: \.offset) { _, item in
                    SettingCard(symbol: item.symbol, title: item.label) { EmptyView() }
                }
            }
            if page.kind == .ready { inputSource }
            if page.kind == .ready || page.kind == .end { chapters }
            ForEach(Array(names.enumerated()), id: \.element) { index, name in
                if name == "theme" {
                    themes
                } else if page.cards == true, index == 0 {
                    options(name)
                } else {
                    OnboardingSettingRow(model: model, name: name, symbol: symbol, isPlain: page.cards == true, isHighlighted: index == 0)
                        .disabled(page.cards == true && names.first.flatMap(model.value) == .bool(false))
                }
            }
            if let place = page.link { OnboardingEditRow(model: model, title: guide.places[place] ?? place, place: place, symbol: symbol, isHighlighted: names.isEmpty) }
            details
        }
    }

    /// 章のアイコン(設定の画面の左の一覧と同じ SF Symbols)
    private var symbol: String { Self.symbol(of: model.chapter) }

    static func symbol(of chapter: OnboardingGuide.Chapter) -> String {
        typealias Page = SettingsView.Page
        return switch chapter.id {
        case "type": Page.input.symbol
        case "fix": Page.correction.symbol
        case "choose": Page.candidates.symbol
        case "handy": Page.conversion.symbol
        case "palette": Page.palette.symbol
        case "apps": Page.apps.symbol
        case "dict": Page.dictionary.symbol
        case "keys": Page.keys.symbol
        case "look": Page.appearance.symbol
        case "data": Page.learned.symbol
        default: Page.about.symbol
        }
    }

    // MARK: - 初めと終わり

    /// 章のカード．押すとその章へ移る．最初の章は，次へを押したときに進む章
    private var chapters: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Size.cardGap), count: 2), spacing: Size.cardGap) {
            ForEach(guide.chapters.dropFirst()) { chapter in
                let pages = guide.pages(in: chapter)
                Button { model.go(to: pages.lowerBound) } label: {
                    // 舞台の大きい書体では，絵を省いて，長い章の名前を収める
                    SettingCard(symbol: model.stage == nil ? Self.symbol(of: chapter) : nil, title: chapter.name, isHighlighted: pages.lowerBound == model.pageIndex + 1) { EmptyView() }
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityValue(pages.allSatisfy(model.isSeen) ? guide.text("seen") : "\(pages.count) \(guide.text("pages"))")
            }
        }
    }

    /// 入力ソースに無ければ，足す画面を開くボタンを出す．入っていれば何も出さない
    @ViewBuilder private var inputSource: some View {
        if model.inputState == .missing {
            optionCard(title: guide.text("addInput"), selected: true) { model.addInput() }
                .accessibilityHint(guide.text(model.inputFailed ? "addInputFailed" : "addInputNote"))
        }
    }

    // MARK: - 選択肢

    private func options(_ name: String) -> some View {
        ForEach(guide.settings[name]?.options ?? [], id: \.value) { option in
            optionCard(title: option.label.macOS, recommended: isRecommended(option, of: name), selected: model.isChosen(option.value, of: name)) {
                model.choose(option.value, of: name)
            }
            .accessibilityHint(option.note ?? "")
        }
    }

    private func isRecommended(_ option: OnboardingGuide.Setting.Option, of name: String) -> Bool {
        OnboardingValues.defaultValue(name).map(OnboardingPlayer.keyText) == option.value
    }

    private var themes: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Size.cardGap), count: 2), spacing: Size.cardGap) {
            ForEach(guide.settings["theme"]?.options ?? [], id: \.value) { option in
                ThemeTile(preference: ThemePreference(rawValue: option.value) ?? .automatic, title: option.label.macOS,
                          recommended: isRecommended(option, of: "theme") ? guide.text("recommended") : nil, selected: model.isChosen(option.value, of: "theme")) {
                    model.choose(option.value, of: "theme")
                }
            }
        }
    }

    /// 「詳細設定」．設定の画面と同じ，山形のアイコンと名前だけの行で開く
    @ViewBuilder private var details: some View {
        if let names = page.more, !names.isEmpty {
            Button { model.showsDetails.toggle() } label: {
                HStack(spacing: Space.group) {
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).rotationEffect(.degrees(model.showsDetails ? 90 : 0))
                    Text(guide.text("details"))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.secondary)
                .frame(height: Part.rowHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if model.showsDetails {
                ForEach(names, id: \.self) { OnboardingSettingRow(model: model, name: $0, symbol: symbol) }
            }
        }
    }

    // MARK: - 部品

    private func optionCard(title: String, recommended: Bool = false, selected: Bool, action: @escaping () -> Void) -> some View {
        OnboardingOptionCard(title: title, recommended: recommended ? guide.text("recommended") : nil, selected: selected, action: action)
    }
}

extension OnboardingGuide.Overview {
    /// 基本の設定の項目のアイコン(設定の画面の左の一覧と同じもの)
    var symbol: String {
        typealias Page = SettingsView.Page
        return switch page {
        case "switch": Page.keys.symbol
        case "style": Page.input.symbol
        case "live": Page.live.symbol
        case "view": Page.candidates.symbol
        case "theme": Page.appearance.symbol
        default: Page.about.symbol
        }
    }
}

/// カードの背景と枠線(選んだものはアクセントカラーの背景と枠線)
struct OnboardingCard: ViewModifier {
    var isSelected = false
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Size.cardRadius, style: .continuous)
        // 「コントラストを上げる」では，選んでいないカードにも枠線を付ける
        let stroke = isSelected ? Color.accentColor : contrast == .increased ? Color(nsColor: .separatorColor) : .clear
        content
            .background(shape.fill(isSelected ? Color.accentColor.opacity(Shade.cardSelected) : Color.primary.opacity(Shade.cardIdle)))
            .overlay(shape.strokeBorder(stroke, lineWidth: 1.5))
            .contentShape(shape)
    }
}

/// 選択肢のカード．選んだカードはアクセントカラーの枠線と背景，推奨の選択肢にはタグを付ける
private struct OnboardingOptionCard: View {
    let title: String
    let recommended: String?
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Size.cardGap) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                HStack(spacing: Space.inline) {
                    Text(title).font(.headline)
                    if let recommended { RecommendedBadge(title: recommended) }
                }
                Spacer(minLength: 0)
            }
            .padding(Size.cardPadding)
            .modifier(OnboardingCard(isSelected: selected))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// 「推奨」のバッジ
private struct RecommendedBadge: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.caption2.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, Part.tagPaddingX)
            .padding(.vertical, Part.tagPaddingY)
            .background(RoundedRectangle(cornerRadius: Size.badgeRadius, style: .continuous).fill(Color.accentColor))
    }
}

/// テーマのカード．そのテーマの背景・選択・補正の色を小さく並べた見本と名前
private struct ThemeTile: View {
    let preference: ThemePreference
    let title: String
    let recommended: String?
    let selected: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let theme = ResolvedTheme.resolve(preference, appearance: NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua))
        Button(action: action) {
            VStack(alignment: .leading, spacing: Space.stack) {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: Size.cardRadius / 2, style: .continuous).fill(Color(nsColor: theme.surface))
                    VStack(alignment: .leading, spacing: Size.dotGap) {
                        Capsule().fill(Color(nsColor: theme.selection)).frame(width: Size.themeSampleWidth, height: Size.dotSize * 1.6)
                        Capsule().fill(Color(nsColor: theme.text).opacity(0.7)).frame(width: Size.themeSampleWidth * 0.75, height: Size.dotSize / 1.5)
                        Capsule().fill(Color(nsColor: theme.correction)).frame(width: Size.themeSampleWidth * 0.5, height: Size.dotSize / 2)
                    }
                    .padding(Space.group)
                }
                .frame(height: Size.fieldHeight * 1.3)
                .overlay(RoundedRectangle(cornerRadius: Size.cardRadius / 2, style: .continuous).strokeBorder(Color(nsColor: theme.frame).opacity(0.6), lineWidth: 1))
                HStack(spacing: Space.inline) {
                    Text(title).font(.callout.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                    if let recommended { RecommendedBadge(title: recommended) }
                }
            }
            .padding(Size.cardPadding)
            .modifier(OnboardingCard(isSelected: selected))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// アイコンと名前と，右の部品(スイッチ・メニュー・ボタン)のカード
private struct SettingCard<Control: View>: View {
    let symbol: String?
    let title: String
    var isHighlighted = false
    @ViewBuilder let control: Control

    var body: some View {
        HStack(spacing: Size.cardGap) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.title3)
                    .foregroundStyle(isHighlighted ? Color.accentColor : Color.secondary)
                    .frame(width: Size.infoSymbolWidth)
                    .accessibilityHidden(true)
            }
            Text(title).font(.headline).lineLimit(2).minimumScaleFactor(0.8)
            Spacer(minLength: Size.cardGap)
            control
        }
        .padding(.horizontal, Size.cardPadding)
        .padding(.vertical, Space.group)
        .modifier(OnboardingCard(isSelected: isHighlighted))
    }
}

/// 設定の画面で編集する項目．「編集」で，設定の画面のそのページを開く
private struct OnboardingEditRow: View {
    @ObservedObject var model: OnboardingModel
    let title: String
    let place: String
    let symbol: String
    var isHighlighted = false

    var body: some View {
        SettingCard(symbol: symbol, title: title, isHighlighted: isHighlighted) {
            Button(model.guide.text("edit")) { model.edit(place) }
                .fixedSize()
                .accessibilityLabel("\(title)、\(model.guide.editText(place))")
        }
    }
}

/// 設定の 1 項目: 名前と，種類に合わせた部品．isPlain なら，選択肢のカードの下に添える行として，背景を付けない
private struct OnboardingSettingRow: View {
    @ObservedObject var model: OnboardingModel
    let name: String
    let symbol: String
    var isPlain = false
    var isHighlighted = false

    var body: some View {
        if let setting = model.guide.settings[name] {
            switch setting.kind {
            case .toggle:
                SettingCard(symbol: symbol, title: setting.label, isHighlighted: isHighlighted) {
                    Toggle(setting.label, isOn: Binding(get: { model.value(name) == .bool(true) }, set: { model.set(name, .bool($0)) }))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
            case .num:
                OnboardingSlider(setting: setting, value: number, isPlain: isPlain) { model.set(name, .number($0)) }
                    .frame(maxWidth: .infinity)
                    .modifier(RowBackground(isPlain: isPlain))
            // どのプリセットとも違うキー設定の表は，利用者の変更を消さないよう，ここでは替えない
            case .pick where name == OnboardingValues.keymapPreset && model.value(name) == nil:
                OnboardingEditRow(model: model, title: setting.label, place: "keys", symbol: symbol, isHighlighted: isHighlighted)
            case .pick:
                if isPlain {
                    LabeledContent(setting.label) { picker(setting) }
                } else {
                    HStack {
                        Text(setting.label).font(.callout)
                        Spacer()
                        picker(setting)
                    }
                    .modifier(RowBackground(isPlain: false))
                }
            case .list, .note:
                OnboardingEditRow(model: model, title: setting.label, place: setting.place ?? "", symbol: symbol, isHighlighted: isHighlighted)
            }
        }
    }

    private var number: Double {
        if case .number(let value)? = model.value(name) { value } else { 0 }
    }

    private func picker(_ setting: OnboardingGuide.Setting) -> some View {
        Picker(setting.label, selection: Binding(get: { model.value(name).map(OnboardingPlayer.keyText) ?? "" }, set: { model.choose($0, of: name) })) {
            ForEach(OnboardingValues.options(of: name, setting: setting, current: model.value(name)), id: \.value) { option in
                let isRecommended = isPlain && OnboardingValues.defaultValue(name).map(OnboardingPlayer.keyText) == option.value
                Text(option.label.macOS + (isRecommended ? " (\(model.guide.text("recommended")))" : "")).tag(option.value)
            }
        }
        .labelsHidden()
        .fixedSize()
    }
}

/// 名前と選択肢のメニューを並べた行の背景
private struct RowBackground: ViewModifier {
    let isPlain: Bool

    func body(content: Content) -> some View {
        if isPlain {
            content
        } else {
            content
                .padding(.horizontal, Size.cardPadding)
                .padding(.vertical, Space.group)
                .modifier(OnboardingCard())
        }
    }
}

/// 数を選ぶスライダー．動かしているあいだは値だけを見せ，手を離したときに選ぶ(1 段ごとに設定のファイルを書き直さない)
private struct OnboardingSlider: View {
    let setting: OnboardingGuide.Setting
    let value: Double
    /// カードに入れないときは，設定の画面のスライダーと同じ幅にする
    let isPlain: Bool
    let choose: (Double) -> Void
    @State private var editing: Double?

    var body: some View {
        let shown = editing ?? value
        LabeledContent {
            HStack {
                // 目盛りは，設定の画面のスライダー(SecondsSlider)と同じく，刻みに合わせて出る
                Slider(value: Binding(get: { shown }, set: { editing = setting.snapped($0) }), in: (setting.min ?? 0)...(setting.max ?? 1), step: setting.step ?? 1) { isEditing in
                    guard !isEditing, let editing else { return }
                    choose(editing)
                    self.editing = nil
                }
                .frame(width: isPlain ? DesignTokens.Size.Settings.secondsSliderWidth : Size.sliderWidth)
                .accessibilityLabel(setting.label)
                .accessibilityValue(setting.numberText(shown))
                // 1 段ずつ動かす(読み上げの操作では，手を離したことが届かない)
                .accessibilityAdjustableAction { direction in
                    let step = setting.step ?? 1
                    switch direction {
                    case .increment: choose(setting.snapped(value + step))
                    case .decrement: choose(setting.snapped(value - step))
                    @unknown default: break
                    }
                }
                Text(setting.numberText(shown))
                    .monospacedDigit()
                    .fixedSize()
                    .frame(minWidth: isPlain ? DesignTokens.Size.Settings.secondsLabelWidth : Size.valueWidth, alignment: .trailing)
                    .accessibilityHidden(true)
            }
        } label: {
            Text(setting.label).font(isPlain ? .body : .callout).lineLimit(1).minimumScaleFactor(0.8).accessibilityHidden(true)
        }
    }
}
