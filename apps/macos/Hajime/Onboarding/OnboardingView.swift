import AppKit
import HajimeApplication
import HajimeDomain
import SwiftUI

private typealias Space = DesignTokens.Size.Space
private typealias Size = DesignTokens.Size.Onboarding
private typealias Shade = DesignTokens.Opacity.Onboarding

/// 初期設定ウィザード(基本の設定と機能の紹介)．左に動く見本の舞台，右にページ(題・選択肢)と進み具合．
/// 機能は，文ではなく見本の動きで伝える．章・ページ・場面・読み上げの文は design/onboarding/pages.json にある(Windows と Linux も同じファイルを読む)
struct OnboardingView: View {
    @ObservedObject var model: OnboardingModel

    static var size: CGSize { CGSize(width: Size.width, height: Size.height) }

    var body: some View {
        HStack(spacing: 0) {
            OnboardingStageView(model: model)
            OnboardingSide(model: model)
        }
        // タイトルバーの下まで広げる(ウィンドウの大きさは OnboardingWindowController が決める)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .animation(model.reducesMotion ? nil : .easeInOut(duration: DesignTokens.Motion.Onboarding.page / 1000), value: model.pageIndex)
    }
}

struct OnboardingSide: View {
    @ObservedObject var model: OnboardingModel
    @AccessibilityFocusState private var isTitleFocused: Bool

    /// 中身の幅
    static let width = Size.width - Size.stageWidth - Size.padding * 2

    private var pages: Range<Int> { model.chapterPages }

    var body: some View {
        VStack(alignment: .leading, spacing: Size.cardGap) {
            header
            ScrollView {
                OnboardingPageContent(model: model)
                    // カードの枠線がスクロールの端で切れないように空ける
                    .padding(.vertical, Space.inset)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            // ウィンドウが低くて入らないときは，スクロールできることが分かるようにする
            .scrollIndicators(.automatic)
            .id(model.pageIndex)
            footer
        }
        .padding(Size.padding)
        // ページを移ったら，題から読み上げる
        .onChange(of: model.pageIndex) { isTitleFocused = true }
    }

    // MARK: - 見出し

    private var header: some View {
        VStack(alignment: .leading, spacing: Space.stack) {
            Text("\(model.pageIndex - pages.lowerBound + 1) / \(pages.count)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .accessibilityLabel("\(model.chapter.name) \(model.pageIndex - pages.lowerBound + 1) / \(pages.count)")
            Text(model.page.title)
                .font(.largeTitle.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($isTitleFocused)
            // 通信のように，選ぶ前に知らせる必要があることだけ
            if let notice = model.page.notice {
                OnboardingWrappedText(text: notice, style: .callout, width: Self.width).foregroundStyle(.secondary)
            }
        }
        .id(model.pageIndex)
    }

    // MARK: - 足元

    private var footer: some View {
        HStack(spacing: Size.cardGap) {
            if model.saveFailed {
                Text(model.guide.text("saveFailed"))
                    .font(.callout)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                dots
            }
            Spacer()
            // 終わりのページは，主なボタンが同じ働きをする
            if model.page.kind != .end {
                Button(model.closeTitle) { model.finish() }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
            if model.pageIndex > 0 {
                Button(model.guide.text("back")) { model.back() }
                    .controlSize(.large)
            }
            Button(model.nextTitle) { model.advance() }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        }
    }

    /// 進み具合の点(章のページごと)
    private var dots: some View {
        HStack(spacing: Size.dotGap) {
            ForEach(pages, id: \.self) { index in
                Circle()
                    .fill(index == model.pageIndex ? Color.accentColor : Color.secondary.opacity(Shade.cardSelected * 3))
                    .frame(width: Size.dotSize, height: Size.dotSize)
            }
        }
        .accessibilityHidden(true)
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
