import AppKit
import HajimeApplication
import HajimeDomain
import SwiftUI

private typealias Space = DesignTokens.Size.Space
private typealias Part = DesignTokens.Size.Part
private typealias Size = DesignTokens.Size.Onboarding
private typealias Shade = DesignTokens.Opacity.Onboarding

/// ページに並べるもの: 設定，詳細設定，補足，操作，関連する項目
struct OnboardingPageContent: View {
    @ObservedObject var model: OnboardingModel

    private var guide: OnboardingGuide { model.guide }
    private var page: OnboardingGuide.Page { model.page }

    var body: some View {
        VStack(alignment: .leading, spacing: Size.cardGap) {
            if page.kind == .welcome { welcome }
            if page.kind == .ready { inputSource }
            if model.endsHere { chapters }
            ForEach(page.set ?? [], id: \.self) { name in
                if name == "theme" {
                    themes
                } else if page.cards == true {
                    cards(name)
                } else {
                    OnboardingSettingRow(model: model, name: name)
                }
            }
            if let command = page.macCommand { OnboardingCommandRow(guide: guide, command: command) }
            if let place = page.link { editRow(place) }
            details
            notes
            operations
            related
        }
    }

    // MARK: - 初めと終わり

    @ViewBuilder private var welcome: some View {
        OnboardingActionButton(title: guide.text("quick"), note: guide.text("quickNote")) { model.startWithRecommended() }
        ForEach(Array(guide.overview.enumerated()), id: \.offset) { index, item in
            HStack(spacing: Space.group) {
                Text(String(index + 1))
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: Size.checkSize, height: Size.checkSize)
                    .background(Circle().fill(Color.accentColor))
                Text(item.label)
                Spacer(minLength: 0)
                Text(item.note).font(.callout).foregroundStyle(.secondary)
            }
            .frame(height: Part.rowHeight)
            .accessibilityElement(children: .combine)
        }
    }

    /// 日本語を打てる状態になっているか．確かめられないときは何も出さない
    @ViewBuilder private var inputSource: some View {
        switch model.inputState {
        case .unknown: EmptyView()
        case .missing: OnboardingActionButton(title: guide.text("addInput"), note: guide.text(model.inputFailed ? "addInputFailed" : "addInputNote")) { model.addInput() }
        case .added:
            // 「%@ で」の空きは，キーの名前のためのもの．ことばを入れるときは詰める
            note([guide.text("inputAdded"), guide.text("inputSwitch").replacingOccurrences(of: "%@ ", with: UIStrings.Onboarding.inputMenu)])
        }
    }

    private var chapters: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Size.cardGap), count: 2), spacing: Size.cardGap) {
            ForEach(guide.chapters.dropFirst()) { chapter in
                let pages = guide.pages(in: chapter)
                Button { model.go(to: pages.lowerBound) } label: {
                    HStack(spacing: Space.group) {
                        RoundedRectangle(cornerRadius: Part.tagRadius).fill(OnboardingStageColors(chapter.color).disc)
                            .frame(width: Size.chapterMarkWidth, height: Size.chapterMarkHeight)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(chapter.name).font(.callout.weight(.semibold)).lineLimit(1)
                            Text(pages.allSatisfy(model.isSeen) ? guide.text("seen") : "\(pages.count) \(guide.text("pages"))")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, Size.cardPadding)
                    .frame(height: Size.rowHeight)
                    .modifier(OnboardingCard())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
            }
        }
    }

    // MARK: - 設定

    /// 選択肢を縦に並べたカード
    private func cards(_ name: String) -> some View {
        ForEach(guide.settings[name]?.options ?? [], id: \.value) { option in
            let isSelected = model.isChosen(option.value, of: name)
            Button { model.set(name, .string(option.value)) } label: {
                HStack(spacing: Size.cardGap) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    VStack(alignment: .leading, spacing: Space.fine) {
                        Text(option.label.macOS).font(.headline)
                        if let note = option.note { Text(note).font(.callout).foregroundStyle(.secondary) }
                    }
                    Spacer(minLength: 0)
                    if OnboardingValues.defaultValue(name) == .string(option.value) {
                        Text(guide.text("isDefault")).font(.callout).foregroundStyle(.secondary)
                    }
                }
                .padding(Size.cardPadding)
                .modifier(OnboardingCard(isSelected: isSelected))
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
    }

    /// テーマのカード．そのテーマの背景・文字・選択の色を小さく並べた見本と名前
    private var themes: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Size.cardGap), count: 4), spacing: Size.cardGap) {
            ForEach(guide.settings["theme"]?.options ?? [], id: \.value) { option in
                let isSelected = model.isChosen(option.value, of: "theme")
                Button { model.set("theme", .string(option.value)) } label: {
                    VStack(spacing: Space.stack) {
                        OnboardingThemeSample(theme: ResolvedTheme.resolve(ThemePreference(rawValue: option.value) ?? .automatic))
                        Text(option.label.macOS).font(.caption).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .padding(Space.inset)
                    .modifier(OnboardingCard(isSelected: isSelected))
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    private func editRow(_ place: String) -> some View {
        Button(guide.editText(place)) { model.edit(place) }
            .buttonStyle(.link)
            .padding(.horizontal, Size.cardPadding)
            .frame(maxWidth: .infinity, minHeight: Size.rowHeight, alignment: .leading)
            .modifier(OnboardingCard())
    }

    /// 「詳細設定」．開くまで項目を出さない
    @ViewBuilder private var details: some View {
        if let names = page.more, !names.isEmpty {
            Button { model.showsDetails.toggle() } label: {
                HStack(spacing: Space.group) {
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).rotationEffect(.degrees(model.showsDetails ? 90 : 0))
                    Text("\(guide.text("details")) (\(names.count))")
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.secondary)
                .frame(height: Part.rowHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(model.showsDetails ? .isSelected : [])
            if model.showsDetails {
                ForEach(names, id: \.self) { OnboardingSettingRow(model: model, name: $0) }
            }
        }
    }

    // MARK: - 説明

    @ViewBuilder private var notes: some View {
        let notes = guide.macNotes(page)
        if !notes.isEmpty { note(notes) }
    }

    private func note(_ texts: [String]) -> some View {
        VStack(alignment: .leading, spacing: Space.stack) {
            ForEach(texts, id: \.self) { OnboardingWrappedText(text: $0, style: .callout, width: OnboardingSide.width - Size.cardPadding) }
        }
        .foregroundStyle(.secondary)
        .padding(.leading, Size.cardPadding)
        .overlay(alignment: .leading) { Capsule().fill(Color(nsColor: .separatorColor)).frame(width: Space.fine) }
        .padding(.vertical, Space.stack)
    }

    private func heading(_ name: String) -> some View {
        Text(guide.text(name))
            .font(.callout.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.top, Space.group)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var operations: some View {
        if let operations = page.ops, !operations.isEmpty {
            VStack(alignment: .leading, spacing: Space.stack) {
                heading("operations")
                ForEach(Array(operations.enumerated()), id: \.offset) { _, operation in
                    HStack(spacing: Space.group) {
                        HStack(spacing: Space.inline) {
                            ForEach(Array(operation.key.split(separator: "+").enumerated()), id: \.offset) { _, key in
                                OnboardingInlineKey(label: guide.macKeyLabel(String(key), single: false))
                            }
                        }
                        .frame(width: Size.keyWidth, alignment: .leading)
                        Text(operation.text).font(.callout)
                        Spacer(minLength: 0)
                    }
                    .frame(height: Size.stillSize)
                    .accessibilityElement(children: .combine)
                    Divider()
                }
            }
        }
    }

    @ViewBuilder private var related: some View {
        if let related = page.see, !related.isEmpty {
            VStack(alignment: .leading, spacing: Space.stack) {
                heading("related")
                WrappingStack(spacing: Space.group, rowSpacing: Space.stack) {
                    ForEach(related.compactMap(guide.pageIndex), id: \.self) { index in
                        Button { model.go(to: index) } label: {
                            Text(guide.pages[index].title)
                                .font(.callout)
                                .foregroundStyle(Color(nsColor: .linkColor))
                                .padding(.horizontal, Size.cardPadding)
                                .frame(height: Size.chipHeight)
                                .overlay(Capsule().strokeBorder(Color(nsColor: .separatorColor), lineWidth: Part.stroke))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

/// 説明の付いた大きなボタン(推奨設定で開始・入力ソースに追加)
private struct OnboardingActionButton: View {
    let title: String
    let note: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: Space.stack) {
                Text(title).font(.headline)
                OnboardingWrappedText(text: note, style: .callout, width: OnboardingSide.width - Size.cardPadding * 2)
            }
            .foregroundStyle(.white)
            .padding(Size.cardPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Size.cardRadius, style: .continuous).fill(Color.accentColor))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

/// カードの背景と枠線(選んだものはアクセントの色の背景と枠線)
struct OnboardingCard: ViewModifier {
    var isSelected = false
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Size.cardRadius, style: .continuous)
        // 「コントラストを上げる」では，選んでいないカードにも枠線を付ける
        let stroke = isSelected ? Color.accentColor : contrast == .increased ? Color(nsColor: .separatorColor) : .clear
        content
            .background(shape.fill(isSelected ? Color.accentColor.opacity(Shade.cardSelected) : Color.primary.opacity(Shade.cardIdle)))
            .overlay(shape.strokeBorder(stroke, lineWidth: isSelected ? Space.fine : Part.stroke))
            .contentShape(shape)
    }
}

/// 操作の一覧のキー
private struct OnboardingInlineKey: View {
    let label: String

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Part.tagRadius, style: .continuous)
        Text(label)
            .font(.callout.weight(.semibold))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, Space.inset)
            .frame(minWidth: Size.badgeHeight, minHeight: Size.badgeHeight)
            .background(shape.fill(Color.primary.opacity(Shade.cardIdle)))
            .overlay(shape.strokeBorder(Color(nsColor: .separatorColor), lineWidth: Part.stroke))
    }
}

private struct OnboardingThemeSample: View {
    let theme: ResolvedTheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: theme.isRounded ? Part.rowRadius : 0, style: .continuous)
        let text = Color(nsColor: theme.text).opacity(Shade.swatchText)
        VStack(alignment: .leading, spacing: Space.stack) {
            bar(text).frame(width: Size.themeSampleWidth)
            bar(Color(nsColor: theme.selection))
            bar(text).frame(width: Size.themeSampleWidth * 0.75)
        }
        .padding(.horizontal, Space.group)
        .frame(height: Size.themeSampleHeight)
        .background(shape.fill(Color(nsColor: theme.surface.withAlphaComponent(1))))
        .overlay(shape.strokeBorder(Color(nsColor: theme.frame).opacity(Shade.swatchFrame), lineWidth: Part.stroke))
        .accessibilityHidden(true)
    }

    private func bar(_ color: Color) -> some View {
        RoundedRectangle(cornerRadius: theme.isRounded ? Size.dotSize / 2 : 0).fill(color).frame(height: Size.dotSize)
    }
}

/// 設定の 1 項目: 名前と，種類に合わせた部品
private struct OnboardingSettingRow: View {
    @ObservedObject var model: OnboardingModel
    let name: String

    /// 並べたボタンで出す選択肢の数と，文字の数の上限(これより多ければメニューにする)
    private static let segments = 4
    private static let segmentLetters = 14

    var body: some View {
        if let setting = model.guide.settings[name] {
            content(setting)
                .padding(.horizontal, Size.cardPadding)
                .padding(.vertical, Space.group)
                .frame(maxWidth: .infinity, minHeight: Size.rowHeight, alignment: .leading)
                .modifier(OnboardingCard())
        }
    }

    @ViewBuilder private func content(_ setting: OnboardingGuide.Setting) -> some View {
        switch setting.kind {
        case .toggle:
            HStack(spacing: Size.cardGap) {
                label(setting)
                Toggle(setting.label, isOn: Binding(get: { model.value(name) == .bool(true) }, set: { model.set(name, .bool($0)) }))
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
        case .num:
            HStack(spacing: Size.cardGap) {
                label(setting)
                OnboardingSlider(setting: setting, value: number) { model.set(name, .number($0)) }
            }
        case .pick:
            // どのプリセットとも違うキー設定の表は，利用者の変更を消さないよう，ここでは替えない
            if name == OnboardingValues.keymapPreset, model.value(name) == nil {
                editing(setting, place: "keys")
            } else {
                // 1 行に収まらなければ，部品を名前の下に置く
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Size.cardGap) {
                        Text(setting.label).fixedSize()
                        Spacer(minLength: 0)
                        picker(setting)
                    }
                    VStack(alignment: .leading, spacing: Space.stack) {
                        Text(setting.label)
                        picker(setting)
                    }
                }
            }
        case .list, .note:
            editing(setting, place: setting.place ?? "")
        }
    }

    private var number: Double {
        if case .number(let value)? = model.value(name) { value } else { 0 }
    }

    private func label(_ setting: OnboardingGuide.Setting) -> some View {
        Text(setting.label)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityHidden(true)
    }

    private func editing(_ setting: OnboardingGuide.Setting, place: String) -> some View {
        HStack(spacing: Size.cardGap) {
            label(setting)
            Button(model.guide.editText(place)) { model.edit(place) }
                .buttonStyle(.link)
                .font(.callout)
                .fixedSize()
                .accessibilityLabel("\(setting.label)、\(model.guide.editText(place))")
        }
    }

    @ViewBuilder private func picker(_ setting: OnboardingGuide.Setting) -> some View {
        let options = OnboardingValues.options(of: name, setting: setting, current: model.value(name))
        let letters = options.reduce(0) { $0 + $1.label.macOS.count }
        let picker = Picker(setting.label, selection: Binding(get: { model.value(name).map(OnboardingPlayer.keyText) ?? "" }, set: { model.set(name, .string($0)) })) {
            ForEach(options, id: \.value) { Text($0.label.macOS).tag($0.value) }
        }
        .labelsHidden()
        .fixedSize()
        if options.count <= Self.segments, letters <= Self.segmentLetters {
            picker.pickerStyle(.segmented)
        } else {
            picker.pickerStyle(.menu)
        }
    }
}

/// 数を選ぶスライダー．動かしているあいだは値だけを見せ，手を離したときに選ぶ(1 段ごとに設定のファイルを書き直さない)
private struct OnboardingSlider: View {
    let setting: OnboardingGuide.Setting
    let value: Double
    let choose: (Double) -> Void
    @State private var editing: Double?

    var body: some View {
        let shown = editing ?? value
        Slider(value: Binding(get: { shown }, set: { editing = setting.snapped($0) }), in: (setting.min ?? 0)...(setting.max ?? 1)) { isEditing in
            guard !isEditing, let editing else { return }
            choose(editing)
            self.editing = nil
        }
        .frame(width: Size.sliderWidth)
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
            .font(.callout)
            .monospacedDigit()
            .frame(width: Size.valueWidth, alignment: .trailing)
            .accessibilityHidden(true)
    }
}

/// 利用者がターミナルで実行するコマンドと，コピーのボタン
private struct OnboardingCommandRow: View {
    let guide: OnboardingGuide
    let command: String
    @State private var isCopied = false

    var body: some View {
        HStack(spacing: Size.cardGap) {
            Text(command)
                .font(.callout.monospaced())
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(guide.text(isCopied ? "copied" : "copy")) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
                isCopied = true
            }
            .fixedSize()
        }
        .padding(Size.cardPadding)
        .modifier(OnboardingCard())
    }
}
