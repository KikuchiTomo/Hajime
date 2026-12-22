import AppKit
import HajimeApplication
import HajimeDomain
import SwiftUI

private typealias Space = DesignTokens.Size.Space
private typealias Part = DesignTokens.Size.Part
private typealias Size = DesignTokens.Size.Onboarding
private typealias Shade = DesignTokens.Opacity.Onboarding
private typealias Motion = DesignTokens.Motion.Onboarding

/// 初期設定ウィザード(基本の設定と機能の紹介．11 章)．左に動く見本の舞台，右にページの説明と設定を置き，「一覧」で全ページを重ねて出す．
/// 章・ページ・文・場面は design/onboarding/pages.json にある(Windows と Linux も同じファイルを読む)
struct OnboardingView: View {
    @ObservedObject var model: OnboardingModel

    static var size: CGSize { CGSize(width: Size.width, height: Size.height) }

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                OnboardingStageView(model: model)
                OnboardingSide(model: model)
            }
            .disabled(model.showsContents)
            .accessibilityHidden(model.showsContents)
            if model.showsContents {
                OnboardingContents(model: model).transition(.opacity)
            }
        }
        .frame(width: Size.width, height: Size.height)
        // タイトルバーの下まで広げる(ウィンドウの大きさは OnboardingWindowController が決める)
        .ignoresSafeArea()
        .background(Color(nsColor: .windowBackgroundColor))
        .animation(model.reducesMotion ? nil : .easeInOut(duration: Motion.page / 1000), value: model.showsContents)
    }
}

/// 右側: 章の名前と一覧・章をスキップ・終了，見出しと説明，設定，操作と関連する項目，進み具合の点と戻る・次へ
struct OnboardingSide: View {
    @ObservedObject var model: OnboardingModel
    @AccessibilityFocusState private var isTitleFocused: Bool

    /// 中身の幅
    static let width = Size.width - Size.stageWidth - Size.padding * 2

    private var guide: OnboardingGuide { model.guide }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            top
            page
                .modifier(Rise(lift: Space.group, duration: Motion.page, reducesMotion: model.reducesMotion))
                .id(model.pageIndex)
            foot
        }
        .padding(.horizontal, Size.padding)
        .padding(.top, Space.window)
        .padding(.bottom, Size.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // ページを移ったら，見出しから読み上げる
        .onChange(of: model.pageIndex) { isTitleFocused = true }
    }

    private var top: some View {
        HStack(spacing: Space.group) {
            Text("\(model.chapter.name)  \(model.pageIndex - model.chapterPages.lowerBound + 1) / \(model.chapterPages.count)")
                .font(.callout.weight(.semibold))
                .foregroundStyle(Color(nsColor: .linkColor))
            Spacer(minLength: 0)
            Button(guide.text("list")) { model.showsContents = true }
            if let next = model.nextChapterPage {
                Button(guide.text("skipChapter")) { model.go(to: next) }
            }
            Button(guide.text("finish")) { model.finish() }
        }
        .buttonStyle(QuietButtonStyle())
        .frame(height: Size.topHeight)
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: Space.stack) {
            OnboardingWrappedText(text: model.page.title, style: .title1, weight: .bold, width: Self.width)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($isTitleFocused)
            OnboardingWrappedText(text: guide.macText(model.page.body), style: .body, width: Self.width)
                .foregroundStyle(.secondary)
            ScrollView {
                OnboardingPageContent(model: model)
                    // カードの枠線がスクロールの端で切れないように空ける
                    .padding(.vertical, Space.group)
                    .padding(.horizontal, Space.group)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            // 中身の左右の端を，見出しとそろえる
            .padding(.horizontal, -Space.group)
        }
        .padding(.top, Space.group)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var foot: some View {
        HStack(spacing: Size.cardGap) {
            if model.saveFailed {
                Text(guide.text("saveFailed"))
                    .font(.callout)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                dots
            }
            Spacer(minLength: 0)
            Button(guide.text("back")) { model.back() }
                .controlSize(.large)
                .disabled(model.pageIndex == 0)
            // 「試し入力」では，確定の Enter で次のページに進まないようにする
            if model.playback.mode == .trial {
                nextButton
            } else {
                nextButton.keyboardShortcut(.defaultAction)
            }
        }
        .padding(.top, Space.group)
    }

    private var nextButton: some View {
        Button(model.nextTitle) { model.advance() }
            .controlSize(.large)
            .buttonStyle(.borderedProminent)
    }

    /// 進み具合の点(章のページごと)
    private var dots: some View {
        HStack(spacing: Size.dotGap) {
            ForEach(model.chapterPages, id: \.self) { index in
                let isCurrent = index == model.pageIndex
                Button { model.go(to: index) } label: {
                    Capsule()
                        .fill(isCurrent ? Color.accentColor : Color.secondary.opacity(Shade.keycapOld))
                        .frame(width: isCurrent ? Size.dotCurrentWidth : Size.dotSize, height: Size.dotSize)
                        // 点は小さいので，上下も押せるようにする
                        .padding(.vertical, Space.group)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(guide.pages[index].title)
                .accessibilityLabel(guide.pages[index].title)
                .accessibilityAddTraits(isCurrent ? .isSelected : [])
            }
        }
    }
}

/// 語の切れ目で折り返す文(折り返し方は OnboardingLines．OS の折り返しは語の途中で切れる)
struct OnboardingWrappedText: View {
    let text: String
    let style: NSFont.TextStyle
    var weight = NSFont.Weight.regular
    let width: CGFloat

    private var font: NSFont { .systemFont(ofSize: NSFont.preferredFont(forTextStyle: style).pointSize, weight: weight) }
    var lines: [String] { OnboardingLines.lines(text, width: Double(width)) { Double(measured($0)) } }

    /// 1 行にしたときの幅
    func measured(_ line: String) -> CGFloat { line.size(withAttributes: [.font: font]).width }

    var body: some View {
        Text(lines.joined(separator: "\n"))
            .font(Font(font))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(text)
    }
}

/// 背景の無い文字だけのボタン(ポインタを載せると背景を付ける)
private struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { QuietButton(configuration: configuration) }
}

private struct QuietButton: View {
    let configuration: ButtonStyleConfiguration
    @State private var isHovered = false

    var body: some View {
        configuration.label
            .font(.callout)
            .foregroundStyle(isHovered ? .primary : .secondary)
            .padding(.horizontal, Space.group)
            .frame(maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: Part.tagRadius, style: .continuous)
                .fill(Color.primary.opacity(isHovered || configuration.isPressed ? Shade.cardIdle : 0))
                .padding(.vertical, Space.inset))
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
    }
}

/// 「一覧」: すべての章とページを 4 列に並べ，見たページにチェックを付ける
private struct OnboardingContents: View {
    @ObservedObject var model: OnboardingModel

    private static let columns = 4

    var body: some View {
        VStack(alignment: .leading, spacing: Space.section) {
            HStack {
                Text(model.guide.text("list")).font(.title2.weight(.bold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button(model.guide.text("close")) { model.showsContents = false }
                    .controlSize(.large)
                    .keyboardShortcut(.cancelAction)
            }
            HStack(alignment: .top, spacing: Space.section) {
                ForEach(Array(arranged.enumerated()), id: \.offset) { _, chapters in
                    VStack(alignment: .leading, spacing: Space.section) {
                        ForEach(chapters, id: \.self) { chapter($0) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Spacer(minLength: 0)
        }
        // 閉じるボタンなどのウィンドウのボタンに重ならないように，上を空ける
        .padding(.top, Size.topHeight)
        .padding([.horizontal, .bottom], Size.padding)
        .frame(width: Size.width, height: Size.height)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    /// 章の途中で列を分けず，行の数がなるべくそろうように分ける
    private var arranged: [[Int]] {
        let lines = model.guide.chapters.map { model.guide.pages(in: $0).count + 2 }
        let height = (lines.max() ?? 1)...lines.reduce(0, +)
        for limit in height {
            var columns: [[Int]] = [[]]
            var used = 0
            for (chapter, count) in lines.enumerated() {
                if used > 0, used + count > limit {
                    columns.append([])
                    used = 0
                }
                columns[columns.count - 1].append(chapter)
                used += count
            }
            if columns.count <= Self.columns { return columns }
        }
        return [Array(lines.indices)]
    }

    private func chapter(_ index: Int) -> some View {
        let chapter = model.guide.chapters[index]
        return VStack(alignment: .leading, spacing: 0) {
            Text(chapter.name)
                .font(.callout.weight(.semibold))
                .foregroundStyle(Color(nsColor: .linkColor))
                .frame(height: Size.contentsLineHeight)
                .accessibilityAddTraits(.isHeader)
            ForEach(model.guide.pages(in: chapter), id: \.self) { page($0) }
        }
    }

    private func page(_ index: Int) -> some View {
        let isSeen = model.isSeen(index)
        let isCurrent = index == model.pageIndex
        return Button { model.go(to: index) } label: {
            HStack(spacing: Space.inline) {
                Image(systemName: "checkmark").font(.caption.weight(.semibold)).foregroundStyle(Color.accentColor).opacity(isSeen ? 1 : 0)
                Text(model.guide.pages[index].title).font(.callout).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.inset)
            .frame(height: Size.contentsLineHeight)
            .background(RoundedRectangle(cornerRadius: Part.tagRadius, style: .continuous).fill(Color.accentColor.opacity(isCurrent ? Shade.cardSelected : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(model.guide.pages[index].title)
        .accessibilityLabel(model.guide.pages[index].title)
        .accessibilityValue(isSeen ? model.guide.text("seen") : "")
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}
