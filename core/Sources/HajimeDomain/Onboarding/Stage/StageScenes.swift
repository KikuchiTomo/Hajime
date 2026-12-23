/// 舞台の窓の上に載せる，ページの中身(題・見本の動き)．押すボタンと設定の部品は，アプリの側が重ねる．
/// 座標は窓の左上を (0, 0) とする 900 × 600
extension StageTheatre {
    /// 入力方式ごとの，キーに見せる字(10 個ずつ 3 段)
    private static let legends: [[String]] = [
        ["QWERTYUIOP", "ASDFGHJKL;", "ZXCVBNM,./"], ["たていすかんなにらせ", "ちとしはきくまのりれ", "つさそひこみもねるめ"], ["qwertyuiop", "asdfghjkl;", "zxcvbnm,./"],
        ["qwertyuiop", "asdfghjkl;", "zxcvbnm,./"], ["。かたこさらちくつ、", "うしてけせはときいん", ".ひすふへめそねほ・"],
    ]
    /// 版の数字の，替わる前・替わったあと・回る回数(0 は回らない)
    /// 開いた帯と閉じた帯の幅
    public static let slatWidths = (open: 322.0, closed: 48.0)

    /// index 番目のテーマの帯の場所(窓の座標)
    public static func slat(_ index: Int, chosen: Int) -> StageRect {
        let after = index > chosen ? slatWidths.open - slatWidths.closed : 0
        return StageRect(46 + Double(index) * (slatWidths.closed + 6) + after, 104, index == chosen ? slatWidths.open : slatWidths.closed, 374)
    }

    /// 章の一覧の札の並び
    private static let tileColumns = 5

    /// index 番目の章の札の場所(窓の座標)
    public static func tile(_ index: Int) -> StageRect {
        let gap = 14.0, height = 186.0, width = (window.width - 84 - gap * Double(tileColumns - 1)) / Double(tileColumns)
        return StageRect(42 + Double(index % tileColumns) * (width + gap), 100 + Double(index / tileColumns) * (height + gap), width, height)
    }

    /// 機能の紹介の章の一覧．章の光の色の札を並べる．見たページの割合を，足元の線で示す
    private func paintContents(_ canvas: any StageCanvas, _ facts: StageFacts, _ elapsed: Double) {
        let shown = content.alpha
        for (index, chapter) in facts.chapters.enumerated() {
            let delay = 60 + Double(index % Self.tileColumns) * 45 + Double(index / Self.tileColumns) * 70, t = clamped((elapsed - delay) / 620)
            let isHovered = facts.hoveredChapter == index
            var rect = Self.tile(index)
            rect.y += (1 - StageEasing(0.16, 1.18, 0.3, 1)(t)) * 46 - (isHovered ? 5 : 0)
            canvas.opacity = shown * min(t / 0.35, 1)
            canvas.softShadow(rect, corner: 18, blur: 16, drop: 8, strength: isHovered ? 0.36 : 0.22)
            canvas.paintSlat(rect, StageTokens.chapters[index % StageTokens.chapters.count])
            for (row, line) in chapter.name.enumerated() {
                StageType(face: faces.heavy, size: 20, spacing: -0.02).draw(canvas, line, left: rect.x + 16, middle: rect.y + 30 + Double(row) * 27, StageTokens.white)
            }
            let bar = StageRect(rect.x + 16, rect.maxY - 18, rect.width - 32, 4)
            canvas.fillRound(bar, radius: 2, StageTokens.white.opacity(0.28))
            if chapter.seen > 0 { canvas.fillRound(StageRect(bar.x, bar.y, max(bar.width * chapter.seen, 4), bar.height), radius: 2, StageTokens.white) }
        }
        canvas.opacity = shown
    }

    func paintScene(_ canvas: any StageCanvas, _ area: StageRect) {
        let content = content
        guard phase == .open, content.alpha > 0 else { return }
        canvas.translate(Self.window.x + content.shift, Self.window.y)
        canvas.opacity = content.alpha
        let facts = shownFacts, elapsed = min(now - entered, 1e7)
        let title = StageType(face: faces.heavy, size: scene.layout == nil || scene.layout == .open ? 30 : 27, spacing: -0.02)
        switch scene {
        case .hero:
            StageType(face: faces.bold, size: 19).draw(canvas, facts.title.first ?? "", left: 58, middle: 67.3, StageTokens.white.opacity(elapsed / 300))
        case .done:
            StageType(face: faces.heavy, size: 34, spacing: -0.02).gather(canvas, facts.title.first ?? "", left: 436, middle: 85, StageTokens.ink, elapsed: elapsed)
        case .tour(_, _, let layout) where layout != .open:
            for (index, line) in facts.title.enumerated() {
                title.gather(canvas, line, left: layout == .left ? 48 : 476, middle: 53 + Double(index) * 39, StageTokens.ink, elapsed: elapsed)
            }
        default:
            title.gather(canvas, facts.title.joined(), left: 46, middle: 53.5, StageTokens.white, elapsed: elapsed)
        }
        switch scene {
        case .setupSwitch: paintHalves(canvas, facts)
        case .style: paintKeyboard(canvas, facts, elapsed)
        case .view: paintWindow(canvas, facts)
        case .theme: paintSlats(canvas, facts, elapsed)
        case .updates: paintVersion(canvas, facts, elapsed)
        case .done: paintSummary(canvas, facts, elapsed)
        case .contents: paintContents(canvas, facts, elapsed)
        case .tour(_, let page, let layout):
            // 替わり目には，次のページの実演を出さない
            if let demo, left == nil { paintDemo(canvas, demo, layout: layout, page: page, elapsed: elapsed) }
        default: break
        }
        canvas.translate(-Self.window.x - content.shift, -Self.window.y)
        canvas.opacity = 1
        if scene == .updates, left == nil { paintNotice(canvas, area) }
    }

    /// 入力モードの切り替え: 左右に大きい A とあ．白い面が，今のモードの側へ移る
    private func paintHalves(_ canvas: any StageCanvas, _ facts: StageFacts) {
        let turned = StageEasing(0.16, 1.5, 0.35, 1)(clamped((now - flipped) / 700))
        for (index, character) in [Character("A"), Character("あ")].enumerated() {
            let isOn = isJapanese == (index == 1), share = isOn ? turned : 1 - turned, left = Double(index) * 444
            let size = 250 * (0.74 + 0.26 * share), ink = StageTokens.white.opacity(0.62).mixed(StageTokens.ink, share)
            // 縦の軸で回って起き上がる
            let wide = isOn ? cosine((1 - min(turned, 1)) * 70 * .pi / 180) : 1
            if let glyph = faces.heavy.glyph(character) {
                canvas.fill(glyph.outline, .stretched(228 + left - glyph.advance / 2 * size * wide, 253.75 + faces.heavy.middle * size, size * wide, size), ink)
            }
            if facts.switchNames.indices.contains(index) {
                StageType(face: faces.bold, size: 16).draw(canvas, facts.switchNames[index], left: 36 + left, middle: 438, ink)
            }
        }
    }

    /// 入力方式: キーが中央から起き上がり，打つキーが光って，右上に文字が出る
    private func paintKeyboard(_ canvas: any StageCanvas, _ facts: StageFacts, _ elapsed: Double) {
        let type = StageType(face: faces.heavy, size: 92, spacing: -0.05)
        type.draw(canvas, typed, left: 854 - type.width(typed), middle: 138.6, StageTokens.white)
        let changed = min(now - flipped, elapsed), size = 25.0
        for (row, keys) in Self.legends[min(facts.style, 4)].enumerated() {
            for (column, key) in keys.enumerated() {
                let index = row * 10 + column, far = length(Double(column) - 4.5, (Double(row) - 1) * 1.6)
                let t = clamped((changed - 140 - far * 62 - scatter(index, 11) * 70) / 620)
                let tall = max(cosine((1 - StageEasing(0.2, 1.5, 0.4, 1)(t)) * -100 * .pi / 180), 0)
                guard t > 0, tall > 0.01 else { continue }
                let x = 50 + Double(column) * 76 + Double(row) * 20, y = 270 + Double(row) * 76, isLit = lit == index
                canvas.fillRound(StageRect(x, y - 34 * tall, 68, 68 * tall), radius: 15 * min(tall, 1), isLit ? StageTokens.white : StageTokens.white.opacity(0.17 * t))
                if let glyph = faces.bold.glyph(key) {
                    canvas.fill(glyph.outline, .stretched(x + 34 - glyph.advance / 2 * size, y + faces.bold.middle * size * tall, size, size * tall), isLit ? StageTokens.ink : StageTokens.white.opacity(t))
                }
            }
        }
    }

    /// 候補の表示: 打っている文の下に，本物の候補ウィンドウを開く
    private func paintWindow(_ canvas: any StageCanvas, _ facts: StageFacts) {
        guard let look = facts.look else { return }
        let scale = 1.2, x = 142.0, isList = facts.view > 0, isWhole = facts.view == 2
        let word = isList ? StageList.rows[min(facts.view, 2) - 1][list.row] : tree.word
        let font = StageFont(size: 36, weight: 500, isSerif: look.isSerif), ink = StageTokens.white.opacity(tree.textShown)
        let parts: [String] = isWhole ? [word] : ["写真を", word], chosen = isWhole ? 0 : (isList || tree.isOnSecond ? 1 : 0)
        var left = x
        for (index, text) in parts.enumerated() {
            let width = canvas.textWidth(text, font), isOn = index == chosen
            canvas.text(text, left: left, middle: 112, font, ink)
            canvas.fillRound(StageRect(left + 2, 136, width - 4, isOn ? 4 : 1.5), radius: 0, ink)
            left += width
        }
        let pen = StagePen(canvas: canvas, x: x, y: 152, scale: scale)
        pen.window(tree.width.value, tree.height.value, look)
        // 伸びている途中の字が，ウィンドウからはみ出さないようにする
        canvas.pushClip(StageRect(x + 1, 153, tree.width.value * scale - 2, tree.height.value * scale - 2))
        if isList {
            list.paint(pen, look, StageList.rows[min(facts.view, 2) - 1], variants: facts.variants, keys: [("⇧ ␣", "文字種"), ("⌥ ↓", "表形式")])
        } else {
            tree.paint(pen, look)
        }
        canvas.popClip()
    }

    /// テーマ: 縦の帯が扉のように開き，開いた所に，そのテーマの本物のツリー表示が出る
    private func paintSlats(_ canvas: any StageCanvas, _ facts: StageFacts, _ elapsed: Double) {
        let opened = StageEasing(0.2, 1.12, 0.3, 1)(clamped((now - flipped) / 750))
        // 下からせり上がるあいだ，足元のボタンと重ならないように，ボタンの上までで切る
        canvas.pushClip(StageRect(0, 0, Self.window.width, 494))
        for (index, name) in facts.themeNames.enumerated().prefix(StageTokens.themes.count) where index != facts.theme {
            let rise = (1 - StageEasing(0.16, 1.15, 0.3, 1)(clamped((elapsed - 60 - Double(index) * 45) / 900))) * 420 - (facts.hoveredTheme == index ? 8 : 0)
            // 帯は，前に開いていた所から寄ってくる
            var place = Self.slat(index, chosen: facts.theme)
            place.x += (1 - opened) * (index > facts.theme ? 24 : -24)
            place.y += rise
            canvas.paintSlat(place, StageTokens.themes[index])
            let last = StageTokens.themes[index][3], isPale = last.red * 0.3 + last.green * 0.59 + last.blue * 0.11 > 0.62
            paintVertical(canvas, name, center: place.midX, bottom: place.maxY - 16, size: 15, isPale ? StageTokens.ink : StageTokens.white)
        }
        canvas.popClip()
        guard let look = facts.look else { return }
        let scale = 1.08, pen = StagePen(canvas: canvas, x: slot + 12, y: 118, scale: scale)
        pen.window(tree.width.value, tree.height.value, look)
        canvas.pushClip(StageRect(slot + 13, 119, tree.width.value * scale - 2, tree.height.value * scale - 2))
        tree.paint(pen, look)
        canvas.popClip()
        if facts.themeNames.indices.contains(facts.theme) {
            StageType(face: faces.heavy, size: 34, spacing: -0.03).gather(canvas, facts.themeNames[facts.theme], left: slot + 14, middle: 444.4, StageTokens.white, elapsed: min(now - flipped, elapsed))
        }
    }

    /// 縦書き(下の端をそろえる)．のばす棒は縦にする
    private func paintVertical(_ canvas: any StageCanvas, _ text: String, center: Double, bottom: Double, size: Double, _ color: StageColor) {
        let face = faces.bold, pitch = size * 1.06, count = Double(text.count)
        for (index, character) in text.enumerated() {
            guard let glyph = face.glyph(character) else { continue }
            let middle = bottom - (count - Double(index) - 0.5) * pitch
            let place = character == "ー"
                ? StageAffine(a: 0, b: size, c: size, d: 0, dx: center + face.middle * size, dy: middle - glyph.advance / 2 * size)
                : .placed(center - glyph.advance / 2 * size, middle + face.middle * size, size)
            canvas.fill(glyph.outline, place, color)
        }
    }

    /// 更新を自動で確認: 大きな版の数字が回って，新しい版になる
    private func paintVersion(_ canvas: any StageCanvas, _ facts: StageFacts, _ elapsed: Double) {
        let digits = facts.versionDigits.digits, natural = digits.reduce(0) { $0 + ($1.turns == 0 ? 62 : 166.0) }
        // 桁の多い版では，窓に収まるまで縮める
        let fit = min(1, 830 / max(natural, 1)), height = 262 * fit, top = 281 - height / 2, face = StageType(face: faces.heavy, size: 236 * fit)
        let shown = clamped(elapsed / 400), strength = shown * (facts.checksUpdates ? 1 : 0.38), since = renewed.map { min(now - $0, 1e7) }
        // 選ぶ前に知らせること(接続する先と回数)
        if let notice = facts.notice { StageType(face: faces.bold, size: 14).draw(canvas, notice, left: 46, middle: 470, StageTokens.white.opacity(0.9 * shown)) }
        var x = 36.0
        for (index, digit) in digits.enumerated() {
            // 無くなる桁は，回りながら幅が縮む
            let gone = digit.after.isEmpty ? since : nil
            let shrink = gone.map { StageEasing(0.2, 1, 0.3, 1)(clamped(($0 - 500) / 800)) } ?? 0
            let width = (digit.turns == 0 ? 62 : 166 * (1 - shrink)) * fit, alpha = strength * (1 - (gone.map { clamped(($0 - 400) / 500) } ?? 0))
            defer { x += width }
            guard width > 1, alpha > 0 else { continue }
            canvas.pushClip(StageRect(x - 8, top, width + 16, height))
            if digit.turns == 0 {
                face.center(canvas, digit.before, at: x + width / 2, middle: top + height / 2, StageTokens.white.opacity(alpha))
            } else {
                let from = Double(digit.before) ?? 0, to = (Double(digit.after) ?? 0) + Double(digit.turns * 10)
                let turned = since.map { StageEasing(0.45, 0, 0.1, 1.06)(clamped(($0 - Double(index) * 50) / (1250 + Double(index) * 90))) } ?? 0
                let at = from + (to - from) * turned, base = at.rounded(.down)
                for step in 0...1 {
                    let y = top + height / 2 + (base + Double(step) - at) * height
                    // 上と下の端で薄くする
                    let edge = 1 - power(min(abs(y - top - height / 2) / (height * 0.9), 1), 2)
                    face.center(canvas, String(((Int(base) + step) % 10 + 10) % 10), at: x + width / 2, middle: y, StageTokens.white.opacity(alpha * edge))
                }
            }
            canvas.popClip()
        }
    }

    /// 基本の設定の完了: 選んだ値を白い面に並べる
    private func paintSummary(_ canvas: any StageCanvas, _ facts: StageFacts, _ elapsed: Double) {
        let names = StageType(face: faces.bold, size: 14), values = StageType(face: faces.bold, size: 17)
        for (index, row) in facts.summary.enumerated() where row.count == 2 {
            let t = clamped((elapsed - 200 - Double(index) * 65) / 850), rest = 1 - StageEasing(0.16, 1.12, 0.3, 1)(t), alpha = min(t * 2, 1)
            let dx = 34 * rest, y = 152.7 + Double(index) * 48.4 + 22 * rest
            names.draw(canvas, row[0], left: 438 + dx, middle: y, StageTokens.quietInk.opacity(alpha))
            values.draw(canvas, row[1], left: 838 - values.width(row[1]) + dx, middle: y, StageTokens.ink.opacity(alpha))
            canvas.fillRound(StageRect(436 + dx, y + 23.2, 404, 1), radius: 0, StageTokens.rule.opacity(alpha))
        }
    }

    /// 更新のページの，届く通知(画面の右上から出る)
    public static func noticePlace(_ area: StageRect) -> StageRect { StageRect(area.maxX - 352, area.y + 84, 336, 76) }

    /// 通知を見せているか
    public var isNotifying: Bool { notified != nil && phase == .open }

    private func paintNotice(_ canvas: any StageCanvas, _ area: StageRect) {
        guard let notified else { return }
        let slide = (1 - StageEasing(0.16, 1.2, 0.3, 1)(clamped((now - notified) / 800))) * 380
        var rect = Self.noticePlace(area)
        rect.x += slide
        canvas.softShadow(rect, corner: 18, blur: 25, drop: 14, strength: 0.4)
        canvas.fillRound(rect, radius: 18, StageTokens.white)
        let icon = StageRect(rect.x + 18, rect.y + 16, 44, 44)
        canvas.paintSlat(icon, StageTokens.themes[min(shownFacts.theme, StageTokens.themes.count - 1)])
        StageType(face: faces.heavy, size: 24).center(canvas, "あ", at: icon.midX, middle: icon.midY + 1, StageTokens.white)
        StageType(face: faces.bold, size: 13.5, spacing: -0.02).draw(canvas, "新しいバージョンがあります", left: rect.x + 76, middle: rect.y + 28, StageTokens.ink)
        StageType(face: faces.bold, size: 12.5).draw(canvas, "Hajime IME v\(shownFacts.versionDigits.next)", left: rect.x + 76, middle: rect.y + 50, StageTokens.quietInk)
    }
}

extension StageCanvas {
    /// 4 色が上から下へ移る帯
    func paintSlat(_ rect: StageRect, _ colors: [StageColor]) {
        var picture = StagePicture()
        picture.resize(1, 32)
        for row in 0..<32 {
            let at = Double(row) / 31 * 3, index = min(Int(at), 2)
            let color = colors[index].mixed(colors[index + 1], at - Double(index))
            picture.set(0, row, color.red, color.green, color.blue)
        }
        let corner = min(14, rect.width / 3.6)
        var outline: [StagePoint] = []
        for (x, y, start) in [(rect.maxX - corner, rect.y + corner, -90.0), (rect.maxX - corner, rect.maxY - corner, 0), (rect.x + corner, rect.maxY - corner, 90), (rect.x + corner, rect.y + corner, 180)] {
            for step in 0...8 {
                let angle = (start + 11.25 * Double(step)) * .pi / 180
                outline.append(StagePoint(x + corner * cosine(angle), y + corner * sine(angle)))
            }
        }
        fill(picture, in: rect, shape: outline)
    }
}
