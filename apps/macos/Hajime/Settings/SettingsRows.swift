import AppKit
import HajimeDomain
import SwiftUI

/// 節の見出し．項目の名前より大きく太い字にし，上を空けて，ページの切れ目を見出しだけで追えるようにする
struct SettingsHeading: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.title3.weight(.semibold))
            .foregroundStyle(.primary)
            .padding(.top, DesignTokens.Size.Space.section)
    }
}

extension Section where Parent == SettingsHeading, Content: View, Footer == EmptyView {
    /// 見出しの付いた節
    init(heading: String, @ViewBuilder content: () -> Content) {
        self.init(content: content, header: { SettingsHeading(heading) })
    }
}

/// 説明の付いた項目．説明は項目の名前のすぐ下，同じ行の中に置く(別の行にすると，あいだに区切り線が入って別の項目に見える)
struct NotedRow<Content: View, Note: View>: View {
    @ViewBuilder let content: () -> Content
    @ViewBuilder let note: () -> Note

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Size.Space.fine) {
            content()
            note()
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension NotedRow where Note == Text {
    init(_ note: String, @ViewBuilder content: @escaping () -> Content) {
        self.init(content: content) { Text(note) }
    }
}

/// 既定から変えた項目に印と「既定に戻す」ボタンを付ける(項目 48．どこを変えたかを見て，一つずつ戻せるように)
struct ResettableRow<Value: Equatable, Content: View>: View {
    @ObservedObject var model: SettingsModel
    let keyPath: WritableKeyPath<HajimeDomain.Settings, Value>
    @ViewBuilder let content: () -> Content

    var body: some View {
        // 部品と「既定に戻す」は押し間違えないようにまとまりの間だけ離す
        HStack(spacing: DesignTokens.Size.Space.group) {
            content()
            if model.settings[keyPath] != DefaultSettings.settings[keyPath: keyPath] {
                Button {
                    model.update { $0[keyPath: keyPath] = DefaultSettings.settings[keyPath: keyPath] }
                } label: {
                    Image(systemName: "arrow.uturn.backward.circle.fill")
                        .foregroundStyle(.tint)
                }
                .buttonStyle(.borderless)
                .help(UIStrings.Features.restoreDefault)
                .accessibilityLabel(UIStrings.Features.restoreDefault)
            }
        }
    }
}

/// 既定から戻せる，整数を範囲の中で 1 段ずつ選ぶ項目．値はステッパーのすぐ左に置き，選ぶ項目やスライダーの値と同じく右に寄せる
struct ResettableStepper: View {
    @ObservedObject var model: SettingsModel
    let title: String
    let keyPath: WritableKeyPath<HajimeDomain.Settings, Int>
    let range: ClosedRange<Int>
    var step = 1
    /// 読み上げの名前．画面では見出しで分かる言葉を省いた名前(title)を出すときに，省かない名前を渡す
    var name: String?
    /// 今の値を書いた文字(「4 番目」「2 文字以下」)．値はこの行が読んで渡す(ページの全体が値を監視しないように)
    var value: (Int) -> String = { "\($0)" }

    var body: some View {
        ResettableRow(model: model, keyPath: keyPath) {
            LabeledContent(title) {
                HStack {
                    Text(value(model.settings[keyPath])).monospacedDigit()
                    Stepper(title, value: model.binding(keyPath), in: range, step: step).labelsHidden()
                        .accessibilityLabel(name ?? title)
                }
            }
        }
    }
}

/// 設定の項目の値で，中の部品を使えなくする．ページの全体でなく，この部品だけがその項目を監視するので，
/// 項目を変えてもページのほかの行は描き直さない
private struct DisabledBySetting<Value: Equatable>: ViewModifier {
    @ObservedObject var model: SettingsModel
    let keyPath: KeyPath<HajimeDomain.Settings, Value>
    let value: Value
    /// 項目が value のときに使えなくするか(false なら value でないときに使えなくする)
    let disablesOnMatch: Bool

    func body(content: Content) -> some View {
        content.disabled((model.settings[keyPath] == value) == disablesOnMatch)
    }
}

extension View {
    /// 設定の項目が value のあいだ使えなくする
    func disabled<Value: Equatable>(_ model: SettingsModel, when keyPath: KeyPath<HajimeDomain.Settings, Value>, is value: Value) -> some View {
        modifier(DisabledBySetting(model: model, keyPath: keyPath, value: value, disablesOnMatch: true))
    }

    /// 設定の項目が value でないあいだ使えなくする
    func disabled<Value: Equatable>(_ model: SettingsModel, unless keyPath: KeyPath<HajimeDomain.Settings, Value>, is value: Value) -> some View {
        modifier(DisabledBySetting(model: model, keyPath: keyPath, value: value, disablesOnMatch: false))
    }

    /// オン・オフの項目がオフのあいだ使えなくする
    func disabled(_ model: SettingsModel, unless keyPath: KeyPath<HajimeDomain.Settings, Bool>) -> some View {
        disabled(model, unless: keyPath, is: true)
    }
}

/// 既定から戻せる，列挙の値を選ぶ項目
struct ResettablePicker<Value: Hashable & CaseIterable>: View where Value.AllCases: RandomAccessCollection {
    @ObservedObject var model: SettingsModel
    let title: String
    let keyPath: WritableKeyPath<HajimeDomain.Settings, Value>
    var values: [Value] = Array(Value.allCases)
    /// 選択肢を見出しの付いた組に分ける(ChoicePicker)
    var groups: [(title: String, values: [Value])] = []
    /// 名前のすぐ後ろに添える見本(ChoicePicker)
    var example: (reading: String, candidate: String)?
    var titleWidth: CGFloat?
    /// 読み上げの名前(ResettableStepper と同じ)
    var name: String?
    let label: (Value) -> String

    var body: some View {
        ResettableRow(model: model, keyPath: keyPath) {
            ChoicePicker(title: title, selection: model.binding(keyPath), values: values, groups: groups, example: example, titleWidth: titleWidth, label: label)
                .accessibilityLabel(name ?? title)
        }
    }
}

/// 既定から戻せる，オン・オフの項目
struct ResettableToggle: View {
    @ObservedObject var model: SettingsModel
    let title: String
    let keyPath: WritableKeyPath<HajimeDomain.Settings, Bool>
    /// 読み上げの名前(ResettableStepper と同じ)
    var name: String?

    var body: some View {
        ResettableRow(model: model, keyPath: keyPath) {
            Toggle(title, isOn: model.binding(keyPath))
                .accessibilityLabel(name ?? title)
        }
    }
}

/// 既定から戻せるオン・オフの項目で，名前の横にその設定で出る候補の見本(「びーる → 🍺」)をタグの形で添えるもの．
/// 説明の文の代わりに見本で違いを見せる．隣り合う行のタグの左の端をそろえるときは，titleWidth に長いほうの名前の幅を渡す
struct ExampleToggle: View {
    @ObservedObject var model: SettingsModel
    let title: String
    let keyPath: WritableKeyPath<HajimeDomain.Settings, Bool>
    let example: (reading: String, candidate: String)
    var titleWidth: CGFloat?
    /// 読み上げの名前(ResettableStepper と同じ)．見本も続けて読む
    var name: String?

    var body: some View {
        ResettableRow(model: model, keyPath: keyPath) {
            Toggle(isOn: model.binding(keyPath)) {
                HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Size.Space.group) {
                    Text(title).frame(minWidth: titleWidth, alignment: .leading)
                    CandidateExample(reading: example.reading, candidate: example.candidate)
                }
            }
            .accessibilityLabel("\(name ?? title)、\(example.reading)、\(example.candidate)")
        }
    }

    /// 名前のうち長いほうの幅(Form の名前と同じ本文の書体で測る)．名前の欄の最小の幅に使うので，測り方の差で名前が欠けることはない
    static func titleWidth(_ titles: [String]) -> CGFloat {
        let font = NSFont.preferredFont(forTextStyle: .body)
        return titles.map { ($0 as NSString).size(withAttributes: [.font: font]).width.rounded(.up) }.max() ?? 0
    }
}

/// 読みと，その読みで出る候補を並べたタグ(「ねこが → 🐈が」)
struct CandidateExample: View {
    let reading: String
    let candidate: String

    var body: some View {
        HStack(spacing: DesignTokens.Size.Space.inline) {
            Text(reading).foregroundStyle(.secondary)
            Image(systemName: "arrow.right").foregroundStyle(.tertiary).imageScale(.small)
            Text(candidate)
        }
        .font(.callout)
        .padding(.horizontal, DesignTokens.Size.Settings.previewChipPaddingX)
        // 上下の余白は背景にだけ付ける．チップの高さを字の行に収め，見本を置いた行もほかの行と同じ高さにする
        .background {
            RoundedRectangle(cornerRadius: DesignTokens.Size.Settings.previewChipRadius)
                .fill(.quaternary)
                .padding(.vertical, -DesignTokens.Size.Settings.previewChipPaddingY)
        }
        .accessibilityElement(children: .combine)
    }
}

/// 取り込んだ辞書・連想の辞書の 1 行の見出し．開いて詳細を出すボタン・オン・オフのスイッチ・名前と件数・並べ替えのボタンを並べる．
/// DisclosureGroup の見出しに部品を入れると，開閉の部品に部品がまとめられ，VoiceOver ではスイッチを切り替えることも開くこともできないので，
/// 開閉もボタンにして 1 つずつ使えるようにする
struct DictionaryRowHeader: View {
    @Binding var isExpanded: Bool
    let isEnabled: Binding<Bool>
    let name: String
    let summary: String
    let isFirst: Bool
    let isLast: Bool
    let move: (Int) -> Void

    var body: some View {
        // スイッチは名前の 1 行目にそろうので，開閉と並べ替えのボタンも 1 行目の文字の並びにそろえる
        HStack(alignment: .firstTextBaseline) {
            Button { isExpanded.toggle() } label: {
                Image(systemName: "chevron.right")
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .help(isExpanded ? UIStrings.Dictionaries.hideDetails : UIStrings.Dictionaries.showDetails)
            .accessibilityLabel(isExpanded ? UIStrings.Dictionaries.hideDetails : UIStrings.Dictionaries.showDetails)
            // 名前と件数をスイッチのラベルにする(ラベルを隠すと VoiceOver でスイッチを切り替えられない)
            Toggle(isOn: isEnabled) {
                VStack(alignment: .leading) {
                    Text(name)
                    Text(summary).font(.caption).foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)
            Spacer()
            Button { move(-1) } label: { Image(systemName: "chevron.up") }
                .buttonStyle(.borderless).disabled(isFirst).help(UIStrings.Dictionaries.moveUp)
                .accessibilityLabel(UIStrings.Dictionaries.moveUp)
            Button { move(1) } label: { Image(systemName: "chevron.down") }
                .buttonStyle(.borderless).disabled(isLast).help(UIStrings.Dictionaries.moveDown)
                .accessibilityLabel(UIStrings.Dictionaries.moveDown)
        }
    }
}
