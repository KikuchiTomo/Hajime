import AppKit
import HajimeApplication
import HajimeDomain
import SwiftUI

private typealias Space = DesignTokens.Size.Space
private typealias Part = DesignTokens.Size.Part
private typealias Size = DesignTokens.Size.Onboarding
private typealias Shade = DesignTokens.Opacity.Onboarding
private typealias Parts = DesignTokens.OnboardingParts.Part

/// 製品に部品の無い絵: キーボード，設定の画面の一部，1 ページだけの絵(ゲーム・同期など)．四角と文字だけで描く．
/// 中の文字は pages.json の場面にある(ここには書かない)．形は Windows と Linux の wizard::drawing と同じ
struct OnboardingDrawingView: View {
    let drawing: OnboardingDrawing
    let frame: OnboardingFrame
    @ObservedObject var model: OnboardingModel
    /// 入力欄を出さず，絵だけを真ん中に見せるか
    let isAlone: Bool

    /// 舞台の上の文字と線の色
    private var stageText: Color { Color(nsColor: .labelColor) }

    var body: some View {
        Group {
            switch drawing.kind {
            case .form: form
            case .rule: OnboardingRuleEditor(drawing: drawing)
            case .settings: OnboardingSettingsPreview(view: model.preview(ofPlace: drawing.text("page"))).id(model.playCount)
            case .table: table
            case .file: file
            case .keyboard: keyboard
            case .switchKeys: switchKeys
            case .thumbKeys: thumbKeys
            case .chips: chips
            case .toast: toast
            case .handwriting: HandwritingDrawing(strokes: drawing.number("n") ?? 0, theme: ResolvedTheme.resolve(model.theme), reducesMotion: model.reducesMotion)
            case .game: game
            case .calculator: calculator
            case .model: aiModel
            case .privacy: privacy
            case .sync: sync
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isCentered ? .center : .top)
    }

    /// 上下も真ん中に置くか
    private var isCentered: Bool {
        switch drawing.kind {
        case .rule, .settings, .toast, .privacy, .model, .switchKeys, .thumbKeys: false
        case .form, .table, .keyboard: isAlone
        case .file, .chips, .handwriting, .game, .calculator, .sync: true
        }
    }

    private func label(_ name: String) -> String { model.guide.panel.labels[name] ?? "" }

    // MARK: - 設定の画面の絵

    /// 名前と値の行．値が (on) ならスイッチ，[…] ならボタン．hot の行を強調する
    private var form: some View {
        MiniWindow(title: drawing.text("title"), width: Size.screenWidth) {
            VStack(spacing: 0) {
                ForEach(Array(drawing.rows.enumerated()), id: \.offset) { index, row in
                    HStack(spacing: 0) {
                        Text(row.first ?? "")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(width: Size.screenLabelWidth, alignment: .leading)
                        formValue(row.count > 1 ? row[1] : "", isHot: drawing.number("hot") == index)
                    }
                    .frame(height: Size.screenRowHeight)
                }
            }
            .padding(.horizontal, Size.cardPadding)
            .padding(.vertical, Space.inset)
        }
    }

    /// 本物の設定の画面と同じ部品で出す
    @ViewBuilder private func formValue(_ value: String, isHot: Bool) -> some View {
        if value == "(on)" {
            Toggle("", isOn: .constant(true)).toggleStyle(.switch).labelsHidden()
            Spacer(minLength: 0)
        } else if value.hasPrefix("["), value.hasSuffix("]") {
            Button(String(value.dropFirst().dropLast())) {}
                .overlay(RoundedRectangle(cornerRadius: Size.badgeRadius, style: .continuous).strokeBorder(isHot ? Color.accentColor : .clear, lineWidth: Space.fine))
            Spacer(minLength: 0)
        } else {
            OnboardingSampleField(text: value)
                .overlay(RoundedRectangle(cornerRadius: Part.tagRadius, style: .continuous).strokeBorder(isHot ? Color.accentColor : .clear, lineWidth: Space.fine))
        }
    }

    private func cells(_ row: [String], columns: Int, isSelected: Bool = false, font: Font = .body) -> some View {
        HStack(spacing: Space.group) {
            ForEach(0..<columns, id: \.self) { column in
                Text(row.indices.contains(column) ? model.guide.macText(row[column]) : "")
                    .font(font)
                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, Size.cardPadding)
        .frame(height: Size.screenRowHeight)
        .background(isSelected ? Color(nsColor: .selectedContentBackgroundColor) : .clear)
    }

    private func rows(_ rows: [[String]], selected: Int?, font: Font = .body) -> some View {
        let columns = rows.map(\.count).max() ?? 1
        return VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                if index > 0 { Divider() }
                cells(row, columns: columns, isSelected: selected == index, font: font)
            }
        }
    }

    private var table: some View {
        let head = drawing.texts("head")
        let foot = drawing.text("foot")
        return MiniWindow(width: Size.screenTableWidth) {
            VStack(spacing: 0) {
                HStack(spacing: Space.group) {
                    ForEach(Array(head.enumerated()), id: \.offset) { _, title in
                        Text(title).font(.callout.weight(.semibold)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, Size.cardPadding)
                .frame(height: Part.rowHeight)
                Divider()
                rows(drawing.rows, selected: drawing.number("sel"))
                if !foot.isEmpty {
                    Divider()
                    Text(foot)
                        .foregroundStyle(.white)
                        .padding(.horizontal, Size.cardPadding)
                        .frame(height: Part.fieldHeight)
                        .background(RoundedRectangle(cornerRadius: Size.badgeRadius, style: .continuous).fill(Color.accentColor))
                        .padding(Space.window)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
    }

    /// 文字だけのファイル．add は足した行．行を足しても枠の場所が変わらないように，足す行の分も空けておく
    private var file: some View {
        let added = drawing.texts("add")
        let all = drawing.rows + (added.isEmpty ? [] : [added])
        return MiniWindow(title: drawing.text("name"), width: Size.screenWidth) {
            rows(all, selected: added.isEmpty ? nil : all.count - 1, font: .body.monospaced())
                .frame(height: CGFloat(drawing.rows.count + 1) * Size.screenRowHeight + Space.group, alignment: .top)
        }
    }

    // MARK: - キーボードの絵

    /// 刻印どおりのかなと，親指シフト(NICOLA)と，英字のキーの並び
    private static let kanaRows = ["ぬふあうえおやゆよわほへ", "たていすかんなにらせ", "ちとしはきくまのりれけ", "つさそひこみもねるめろ"]
    private static let nicolaRows = ["。かたこさらちくつ，", "うしてけせはときいん", "．ひすふへめそねほ・"]
    private static let qwertyRows = ["qwertyuiop", "asdfghjkl;", "zxcvbnm,./"]

    private var keyboard: some View {
        let isNicola = drawing.isOn("nicola")
        let letters = drawing.texts("letters")
        let rows = drawing.isOn("kana") ? Self.kanaRows : isNicola ? Self.nicolaRows : letters.isEmpty ? Self.qwertyRows : letters
        let longest = CGFloat(rows.map(\.count).max() ?? 1)
        // 段ごとに少しずつ右へずらす．かなの 12 列は，舞台に収まる大きさにする
        let shift = Space.group
        let room = Size.stageWidth - Size.stagePadding * 2 - shift * CGFloat(rows.count - 1) - Size.cellGap * (longest - 1)
        let cell = min(room / longest, Size.cellSize)
        // 濁る字は，同じキーのもとの字と，反対側の親指キーを同時に押す(NICOLA の「じ」は「し」と右の親指)
        let isVoiced = isNicola && frame.hit == "じ"
        let hit = isVoiced ? "し" : frame.hit ?? ""
        return VStack(alignment: .leading, spacing: Size.cellGap) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                HStack(spacing: Size.cellGap) {
                    ForEach(Array(row.uppercased().enumerated()), id: \.offset) { _, letter in
                        Plate(label: String(letter), isHit: String(letter) == hit, width: cell, height: cell)
                    }
                }
                .padding(.leading, shift * CGFloat(index))
            }
            if isNicola {
                HStack(spacing: Size.cellGap) {
                    Plate(label: label("leftThumb"), width: Size.screenLabelWidth, height: cell, font: .callout)
                    Plate(label: label("rightThumb"), isHit: isVoiced, width: Size.screenLabelWidth, height: cell, font: .callout)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .fixedSize()
    }

    /// 入力モードを切り替えるキー．Mac の JIS キーボードの下の 2 段(英数キーとかなキーはスペースの左右)
    private var switchKeys: some View {
        let hit = drawing.text("hit")
        let cell = Size.cellSize
        let wide = cell * 2 + Size.cellGap
        let single = model.usesSingleKey
        // 1 つのキーで切り替えるときは，どちらへ切り替えるのもかなキー
        let isHit = { (key: String) in !hit.isEmpty && (single ? key == "toJa" : key == hit) }
        return VStack(spacing: Size.cellGap) {
            HStack(spacing: Size.cellGap) {
                ForEach(Array("ZXCVBNM".enumerated()), id: \.offset) { _, letter in
                    Plate(label: String(letter), width: cell, height: cell)
                }
            }
            HStack(spacing: Size.cellGap) {
                Plate(label: model.guide.macKeyLabel("toEn", single: false), isHit: isHit("toEn"), width: wide, height: cell, font: .callout)
                Plate(label: "", width: wide * 2 + Size.cellGap, height: cell)
                Plate(label: model.guide.macKeyLabel("toJa", single: false), isHit: isHit("toJa"), width: wide, height: cell, font: .callout)
            }
        }
    }

    /// 1 つの文字キーと，左右の親指キー．hit は S(文字キー)・L・R．上は文字キーだけ，左下は同じ側，右下は反対側の親指キーと同時に押したときの字
    private var thumbKeys: some View {
        let hits = drawing.texts("hit")
        let key = Size.rowHeight + Size.cellSize
        let legend = { (text: String, isOn: Bool) in
            Text(text).font(.title3.weight(.semibold)).opacity(isOn ? 1 : Shade.keycapOld).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        let option = model.guide.settings["thumbShiftKeys"]?.options?.first { model.shown("thumbShiftKeys") == .string($0.value) }
        let names = option.map { $0.label.macOS.components(separatedBy: " / ") } ?? []
        return VStack(spacing: Size.cardGap * 2) {
            Plate(label: "", isHit: hits.contains("S"), width: key, height: key)
                .overlay {
                    VStack(spacing: 0) {
                        legend("し", hits == ["S"])
                        HStack(spacing: 0) {
                            legend("あ", hits.contains("L"))
                            legend("じ", hits.contains("R"))
                        }
                    }
                    .foregroundStyle(Parts.keycapText.swiftUI)
                }
            HStack(spacing: Size.cardGap * 2) {
                ForEach(Array(["leftThumb", "rightThumb"].enumerated()), id: \.offset) { index, name in
                    Plate(label: (names.indices.contains(index) ? names[index] + "\n" : "") + label(name), isHit: hits.contains(index == 0 ? "L" : "R"),
                          width: Size.sliderWidth, height: Size.rowHeight, font: .callout)
                }
            }
        }
    }

    // MARK: - 1 ページだけの絵

    /// 分野の一覧．hot の分野だけオフにする
    private var chips: some View {
        WrappingStack(spacing: Space.group) {
            ForEach(Array(drawing.texts("items").enumerated()), id: \.offset) { index, item in
                let isOn = drawing.number("hot") != index
                HStack(spacing: Space.inline) {
                    Image(systemName: "checkmark").font(.caption.weight(.bold)).opacity(isOn ? 1 : 0)
                    Text(item).font(.callout)
                }
                .foregroundStyle(isOn ? Parts.keycapText.swiftUI : stageText)
                .padding(.horizontal, Size.cardPadding)
                .frame(height: Size.chipHeight)
                .background(Capsule().fill(Parts.keycap.swiftUI.opacity(isOn ? 1 : Shade.stageButton)))
            }
        }
    }

    /// OS の通知．on が false なら，まだ出ていない
    @ViewBuilder private var toast: some View {
        let isOn = drawing.isOn("on")
        HStack(spacing: Size.cardPadding) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: Size.rowHeight, height: Size.rowHeight)
            VStack(alignment: .leading, spacing: Space.stack) {
                Text(drawing.text("title")).font(.headline)
                Text(drawing.text("text")).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(Size.cardPadding)
        .frame(width: Size.screenWidth)
        .background(MiniWindowBackground())
        .opacity(isOn ? 1 : 0)
        .offset(x: isOn || model.reducesMotion ? 0 : Size.screenWidth)
        .animation(model.reducesMotion ? nil : .timingCurve(0.22, 1, 0.36, 1, duration: DesignTokens.Motion.Onboarding.screenOpen / 1000), value: isOn)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    /// ゲームの画面．x は進んだ量，chat は打っている文字，sent は送った文字
    private var game: some View {
        let cell = Size.cellSize
        let ground = Size.illustrationHeight * 0.62
        let chat = drawing.text("chat")
        let sent = drawing.text("sent")
        return ZStack(alignment: .topLeading) {
            Parts.sky.swiftUI
            Parts.grass.swiftUI.offset(y: ground)
            Parts.trunk.swiftUI.frame(width: cell, height: cell * 2).offset(x: Size.illustrationWidth * 0.7, y: ground - cell * 2)
            Parts.leaf.swiftUI.frame(width: cell * 3, height: cell * 1.5).offset(x: Size.illustrationWidth * 0.7 - cell, y: ground - cell * 3)
            RoundedRectangle(cornerRadius: Part.tagRadius).fill(Parts.player.swiftUI)
                .frame(width: cell, height: cell * 1.5)
                .offset(x: cell * (1.5 + CGFloat(drawing.number("x") ?? 0) * 1.5), y: ground - cell)
                .animation(model.reducesMotion ? nil : .easeOut(duration: DesignTokens.Motion.Onboarding.convert / 1000), value: drawing.number("x"))
            if !(chat + sent).isEmpty {
                Text(chat.isEmpty ? sent : chat)
                    .foregroundStyle(Parts.keycap.swiftUI)
                    .padding(.horizontal, Size.cardPadding)
                    .frame(maxWidth: .infinity, minHeight: Part.rowHeight, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: Part.tagRadius).fill(Parts.footer.swiftUI.opacity(Shade.swatchText)))
                    .padding(Space.group)
                    // 送った文字は，打つ欄の 1 つ上に出る
                    .padding(.bottom, chat.isEmpty ? Part.rowHeight : 0)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .frame(width: Size.illustrationWidth, height: Size.illustrationHeight)
        .clipShape(RoundedRectangle(cornerRadius: Size.cardRadius, style: .continuous))
    }

    /// 電卓のボタン(4 列)
    private static let calculatorKeys = ["789÷", "456×", "123−", "0.=+"]

    private var calculator: some View {
        MiniWindow(title: label("calculator"), width: Size.rowHeight * 4 + Space.inline * 3 + Size.cardPadding * 2) {
            VStack(spacing: Space.inline) {
                Text("0").font(.title).frame(maxWidth: .infinity, minHeight: Size.rowHeight, alignment: .trailing)
                ForEach(Self.calculatorKeys, id: \.self) { row in
                    HStack(spacing: Space.inline) {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, key in
                            Text(String(key))
                                .frame(width: Size.rowHeight, height: Part.rowHeight)
                                .background(RoundedRectangle(cornerRadius: Size.badgeRadius, style: .continuous).fill(Color.primary.opacity(Shade.cardIdle)))
                        }
                    }
                }
            }
            .padding(.horizontal, Size.cardPadding)
            .padding(.bottom, Size.cardPadding)
        }
    }

    /// パソコンの中だけで AI が動く様子．on は 0 読み，1 解析中，2 候補を選んだところ
    private var aiModel: some View {
        let step = drawing.number("on") ?? 0
        let words = drawing.texts("b")
        return HStack(spacing: 0) {
            VStack(spacing: Space.group) {
                Text(label("device")).font(.callout)
                HStack(alignment: .top, spacing: Space.group) {
                    ForEach(Array(drawing.texts("a").enumerated()), id: \.offset) { index, reading in
                        VStack(spacing: Space.inset) {
                            Plate(label: reading, isHit: step > 0, height: Size.cellSize)
                            Group {
                                Parts.highlight.swiftUI.frame(width: Space.fine, height: Size.cellSize / 2)
                                Plate(label: words.indices.contains(index) ? words[index] : "", height: Size.cellSize, font: .headline)
                            }
                            .opacity(step > 1 ? 1 : 0)
                        }
                    }
                }
            }
            .padding(Size.cardPadding)
            .background(RoundedRectangle(cornerRadius: Size.cardRadius, style: .continuous).fill(stageText.opacity(Shade.stageButton)))
            blocked.frame(width: Size.valueWidth)
            Text(label("outside")).font(.callout)
        }
        .foregroundStyle(stageText)
        .fixedSize()
    }

    /// 外へ送らないことを示す，点線と×の印
    private var blocked: some View {
        dashes.overlay {
            Image(systemName: "xmark")
                .font(.caption.weight(.bold))
                .foregroundStyle(Parts.keycap.swiftUI)
                .frame(width: Size.stillSize, height: Size.stillSize)
                .background(Circle().fill(Parts.stop.swiftUI))
        }
    }

    private var dashes: some View {
        Dashes().stroke(stageText, style: StrokeStyle(lineWidth: Space.fine, dash: [Space.group, Space.inline]))
            .frame(height: Size.stillSize)
            .padding(.horizontal, Space.inset)
    }

    private func computer(_ lines: [String], width: CGFloat = Size.sliderWidth) -> some View {
        VStack(spacing: Space.fine) {
            VStack(spacing: Space.fine) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in Text(line).font(.callout).lineLimit(1).fixedSize() }
            }
            .foregroundStyle(Parts.keycapText.swiftUI)
            .frame(width: width, height: Size.screenLabelWidth * 0.7)
            .background(RoundedRectangle(cornerRadius: Part.tagRadius).fill(Parts.panel.swiftUI))
            .padding(Space.group)
            .background(RoundedRectangle(cornerRadius: Part.rowRadius).fill(Parts.keycap.swiftUI))
            Capsule().fill(Parts.keycap.swiftUI).frame(width: width + Size.screenRowHeight, height: Space.group)
        }
    }

    private var privacy: some View {
        HStack(spacing: 0) {
            computer([label("typed"), label("learned")])
            blocked
            Text(label("outside"))
                .foregroundStyle(stageText)
                .frame(width: Size.screenLabelWidth, height: Size.rowHeight)
                .background(Capsule().fill(stageText.opacity(Shade.stageButton)))
        }
    }

    /// 2 台のパソコンと共有フォルダ．on が 1 なら，2 台目にも同じ設定がある
    private var sync: some View {
        let items = drawing.texts("a")
        return HStack(spacing: 0) {
            computer(items, width: Size.screenLabelWidth)
            dashes
            VStack(spacing: Space.stack) {
                Image(systemName: "folder.fill").font(.largeTitle).foregroundStyle(Parts.highlight.swiftUI)
                Text(label("sharedFolder")).font(.callout).fixedSize()
            }
            .foregroundStyle(stageText)
            dashes
            computer((drawing.number("on") ?? 0) > 0 ? items : [], width: Size.screenLabelWidth)
        }
    }
}

/// 画面の絵の枠と背景
private struct MiniWindowBackground: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Size.cardRadius, style: .continuous)
        shape.fill(Color(nsColor: .windowBackgroundColor))
            .overlay(shape.strokeBorder(Color(nsColor: .separatorColor), lineWidth: Part.stroke))
            .background(shape.fill(Parts.shadow.swiftUI.opacity(Shade.keycapShadow)).offset(y: Space.inset))
    }
}

/// 設定の画面の一部の絵．上の真ん中に題を出す
private struct MiniWindow<Content: View>: View {
    var title = ""
    let width: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            if !title.isEmpty {
                Text(title).font(.callout.weight(.semibold)).frame(maxWidth: .infinity, minHeight: Part.rowHeight)
                Divider()
            }
            content
        }
        .font(.body)
        .frame(width: width)
        .clipShape(RoundedRectangle(cornerRadius: Size.cardRadius, style: .continuous))
        .background(MiniWindowBackground())
    }
}

/// 白い板(絵の中のキー)と真ん中の文字
private struct Plate: View {
    let label: String
    var isHit = false
    var width: CGFloat?
    let height: CGFloat
    var font = Font.body

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Part.rowRadius, style: .continuous)
        Text(label)
            .font(font)
            .multilineTextAlignment(.center)
            .foregroundStyle(isHit ? Parts.highlightText.swiftUI : Parts.keycapText.swiftUI)
            .padding(.horizontal, width == nil ? Space.group : 0)
            .frame(width: width, height: height)
            .background(shape.fill(isHit ? Parts.highlight.swiftUI : Parts.keycap.swiftUI))
            .background(shape.fill(Parts.shadow.swiftUI.opacity(Shade.keycapShadow)).offset(y: isHit ? 0 : Space.fine))
    }
}

/// 手書きの欄．「田」を 1 画ずつ書き，書き終えたら候補を出す
private struct HandwritingDrawing: View {
    /// 書いた画の数
    let strokes: Int
    let theme: ResolvedTheme
    let reducesMotion: Bool

    /// 縦，横から縦，縦，横，横(欄の大きさを 1 とした位置)
    private static let lines: [[CGPoint]] = [
        [CGPoint(x: 0.25, y: 0.22), CGPoint(x: 0.25, y: 0.78)],
        [CGPoint(x: 0.25, y: 0.22), CGPoint(x: 0.75, y: 0.22), CGPoint(x: 0.75, y: 0.78)],
        [CGPoint(x: 0.5, y: 0.22), CGPoint(x: 0.5, y: 0.78)],
        [CGPoint(x: 0.25, y: 0.5), CGPoint(x: 0.75, y: 0.5)],
        [CGPoint(x: 0.25, y: 0.78), CGPoint(x: 0.75, y: 0.78)],
    ]

    private struct Stroke: Shape {
        let points: [CGPoint]

        func path(in rect: CGRect) -> Path {
            Path { $0.addLines(points.map { CGPoint(x: rect.minX + $0.x * rect.width, y: rect.minY + $0.y * rect.height) }) }
        }
    }

    private struct Cross: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: rect.midX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
                path.move(to: CGPoint(x: rect.minX, y: rect.midY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            }
        }
    }

    var body: some View {
        let frame = RoundedRectangle(cornerRadius: theme.cornerRadius, style: .continuous)
        let line = Color(nsColor: theme.line)
        let dash = DesignTokens.Size.Handwriting.guideDash
        VStack(alignment: .leading, spacing: Space.group) {
            ZStack {
                Cross().stroke(line, style: StrokeStyle(lineWidth: Part.stroke, dash: [dash, dash]))
                RoundedRectangle(cornerRadius: Part.rowRadius).strokeBorder(line, lineWidth: Part.stroke)
                ForEach(Array(Self.lines.enumerated()), id: \.offset) { index, points in
                    Stroke(points: points)
                        .trim(from: 0, to: index < strokes ? 1 : 0)
                        .stroke(Color(nsColor: theme.text), style: StrokeStyle(lineWidth: DesignTokens.Size.Handwriting.strokeWidth, lineCap: .round, lineJoin: .round))
                        .opacity(index < strokes ? 1 : 0)
                        .animation(reducesMotion ? nil : .easeOut(duration: DesignTokens.Motion.Onboarding.convert / 1000), value: strokes)
                }
            }
            .frame(width: Size.illustrationHeight, height: Size.illustrationHeight)
            Text("田")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Color(nsColor: theme.selectionText))
                .frame(width: Size.rowHeight, height: Size.chipHeight)
                .background(RoundedRectangle(cornerRadius: Part.rowRadius).fill(Color(nsColor: theme.selection)))
                .opacity(strokes >= Self.lines.count ? 1 : 0)
        }
        .padding(Size.cardPadding)
        .background(frame.fill(Color(nsColor: theme.surface.withAlphaComponent(1))))
        .overlay(frame.strokeBorder(Color(nsColor: theme.frame), lineWidth: Part.stroke))
    }
}

/// 設定の画面の見本を，舞台の幅に縮めて出す
private struct OnboardingSettingsPreview: NSViewRepresentable {
    let view: NSView?

    private static var size: CGSize {
        let width = Size.stageWidth - Size.stagePadding * 2
        return CGSize(width: width, height: (width * SettingsView.size.height / SettingsView.size.width).rounded())
    }

    func makeNSView(context: Context) -> ScaledHost {
        let host = ScaledHost()
        host.set(view, natural: SettingsView.size)
        host.wantsLayer = true
        host.layer?.cornerRadius = Size.fieldRadius
        host.layer?.masksToBounds = true
        return host
    }

    func updateNSView(_ host: ScaledHost, context: Context) {}

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ScaledHost, context: Context) -> CGSize? { Self.size }
}

/// 単語の登録と変換マクロの登録の見本．設定の画面(RuleListEditor)と同じ欄・「{ }」のボタン・チップ・追加のボタンで描く
private struct OnboardingRuleEditor: View {
    let drawing: OnboardingDrawing
    @FocusState private var focus: String?

    private var isMacro: Bool { drawing.isOn("macro") }
    private var pressed: String { drawing.text("hot") }

    var body: some View {
        let chips = drawing.texts("chips")
        let reference = isMacro ? UIStrings.Templates.macro : UIStrings.Templates.word
        MiniWindow(title: drawing.text("title"), width: Size.stageWidth - Size.stagePadding * 2) {
            if drawing.text("shortcut").isEmpty { editor(chips: chips, reference: reference) } else { shortcut }
        }
        .allowsHitTesting(false)
    }

    private func editor(chips: [String], reference: TemplateReference) -> some View {
        VStack(alignment: .leading, spacing: Size.cardGap) {
            HStack {
                if !isMacro {
                    field(drawing.text("key"), name: "key")
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                }
                field(drawing.text("value"), name: "value")
                Toggle(isOn: .constant(!chips.isEmpty)) { Image(systemName: "curlybraces") }
                    .toggleStyle(FieldAccessoryToggleStyle())
                    .overlay(outline(Part.fieldRadius, isHot: pressed == "braces"))
                Button(UIStrings.Settings.add) {}
                    .overlay(outline(Part.tagRadius, isHot: pressed == "add"))
            }
            .fixedSize(horizontal: false, vertical: true)
            if !drawing.text("result").isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: Space.inline) {
                    Image(systemName: "arrow.turn.down.right")
                    Text(drawing.text("result"))
                }
                .foregroundStyle(.secondary)
            }
            if !chips.isEmpty {
                let matches = reference.groups.flatMap { group in
                    group.items.filter { chips.contains($0.code) }.map { TemplateReference.Match(item: $0, kind: group.kind) }
                }
                TemplatePalette(reference: reference, sample: isMacro ? (drawing.text("text"), drawing.text("reading")) : nil, matches: matches,
                                focus: $focus, pressed: pressed, insert: { _, _ in })
            }
        }
        .padding(Size.cardPadding)
    }

    /// マクロにキーを割り当てる行(設定の画面の MacroShortcutsView と同じ部品)．shortcut は none(まだ無い)・press(キーを待っている)か，割り当てたキー
    private var shortcut: some View {
        HStack(spacing: Space.inline) {
            Text(drawing.text("value"))
                .font(.system(.body, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            Group {
                if drawing.text("shortcut") == "press" {
                    HStack(spacing: Space.inline) {
                        Text(UIStrings.Keys.press)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: DesignTokens.Size.Settings.keymapCaptureHeight)
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                } else {
                    KeyField(stroke: KeyStroke(notation: drawing.text("shortcut")), isRecording: false, onRecord: { _ in }, onChange: { _ in })
                }
            }
            .frame(width: DesignTokens.Size.Settings.keymapKeyWidth)
            .overlay(outline(Part.tagRadius, isHot: pressed == "shortcut"))
        }
        .padding(Size.cardPadding)
    }

    private func field(_ text: String, name: String) -> some View {
        OnboardingSampleField(text: text).overlay(outline(Part.tagRadius, isHot: pressed == name))
    }

    private func outline(_ radius: CGFloat, isHot: Bool) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(isHot ? Color.accentColor : .clear, lineWidth: Space.fine)
    }
}

/// 見本の文字の欄．設定の画面の欄と同じ見た目で，文字を選べず，キーボードの選択も受けない
private struct OnboardingSampleField: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: text)
        field.bezelStyle = .roundedBezel
        field.isEditable = false
        field.isSelectable = false
        field.refusesFirstResponder = true
        field.drawsBackground = true
        field.lineBreakMode = .byTruncatingTail
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) { field.stringValue = text }
}
