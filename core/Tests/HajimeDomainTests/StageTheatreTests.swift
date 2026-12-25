import Foundation
@testable import HajimeDomain
import Testing

/// 初期設定の舞台(光の面と液体の窓)の動き
@Suite("初期設定の舞台")
struct StageTheatreTests {
    /// 描いたものの数と，数でない座標が混ざっていないかを見る口
    private final class Counter: StageCanvas {
        var opacity = 1.0
        private(set) var shapes = 0
        private(set) var isBroken = false
        private(set) var depth = 0

        private func note(_ values: Double...) {
            shapes += 1
            if values.contains(where: { !$0.isFinite }) { isBroken = true }
        }

        func fill(_ outline: StageOutline, _ place: StageAffine, _ color: StageColor) { note(place.a, place.d, place.dx, place.dy, color.alpha) }
        func stroke(_ points: [StagePoint], width: Double, _ color: StageColor) { note(points.first?.x ?? 0, points.last?.y ?? 0, width) }
        func fill(_ picture: StagePicture, in area: StageRect, shape: [StagePoint]?) { note(area.x, area.width, shape?.first?.x ?? 0) }
        func fillRound(_ rect: StageRect, radius: Double, _ color: StageColor) { note(rect.x, rect.y, rect.width, rect.height, radius) }
        func strokeRound(_ rect: StageRect, radius: Double, width: Double, _ color: StageColor) { note(rect.x, rect.width) }
        func text(_ text: String, left: Double, middle: Double, _ font: StageFont, _ color: StageColor) { note(left, middle, font.size) }
        func textWidth(_ text: String, _ font: StageFont) -> Double { Double(text.count) * font.size }
        func pushClip(_ rect: StageRect) { depth += 1 }
        func popClip() { depth -= 1 }
        func translate(_ dx: Double, _ dy: Double) {}
    }

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private static let area = StageRect(0, 0, 1200, 760)
    /// 何回進めるごとに 1 枚描くか
    private static let stepsPerPicture = 10

    private func faces() throws -> StageFaces {
        func bytes(_ weight: String) throws -> [UInt8] {
            [UInt8](try Data(contentsOf: Self.root.appendingPathComponent("design/onboarding/fonts/LINESeedJP-\(weight).subset.ttf")))
        }
        return try #require(StageFaces(heavy: bytes("ExtraBold"), bold: bytes("Bold")))
    }

    /// 時間を 60 分の 1 秒ずつ進めながら，ときどき描き，壊れた座標と，閉じ忘れた切り抜きが無いことを確かめる．
    /// デバッグ版では 1 枚描くのに 0.1 秒ほどかかり，毎回描くと，並べて動くほかのテストの CPU を奪う
    private func run(_ theatre: StageTheatre, from start: Double, for length: Double) -> Double {
        var now = start, count = 0
        while now < start + length {
            now += 1000 / 60
            theatre.step(now)
            count += 1
            guard count % Self.stepsPerPicture == 0 else { continue }
            let canvas = Counter()
            let backdrop = theatre.backdrop(Self.area)
            if let sky = backdrop.sky { canvas.fill(sky.picture, in: sky.area, shape: sky.shape?.first) }
            theatre.paint(canvas, Self.area)
            #expect(!canvas.isBroken && canvas.depth == 0)
        }
        return now
    }

    @Test("始まりから，すべてのページを通って，終わりの場面まで進む")
    func wholeShow() throws {
        let theatre = StageTheatre(faces: try faces(), seed: 3, isCalm: false)
        theatre.start(0)
        #expect(theatre.phase == .intro)
        var now = run(theatre, from: 0, for: 8600)
        #expect(theatre.phase == .open && theatre.scene == .hero)
        for scene in [StageScene.setupSwitch, .style, .live, .view, .theme, .updates, .done, .tour(chapter: 4, page: 40, layout: .left)] {
            theatre.go(scene, StageFacts(), now)
            now = run(theatre, from: now, for: 1200)
            #expect(theatre.scene == scene && theatre.content.alpha == 1)
        }
        theatre.finish(StagePoint(1100, 8), now)
        _ = run(theatre, from: now, for: 5600)
        #expect(theatre.phase == .closed)
    }

    @Test("始まりの暗い所は，透けるウィンドウなら後ろのデスクトップが見える")
    func sheerIntro() throws {
        let theatre = StageTheatre(faces: try faces(), seed: 3, isCalm: false)
        theatre.start(0)
        _ = run(theatre, from: 0, for: 1500)
        #expect(theatre.backdropOpacity(isSheer: true) == 0 && theatre.backdropOpacity(isSheer: false) == 1)
        let sky = try #require(theatre.backdrop(Self.area, isSheer: true).sky)
        let alpha = stride(from: 3, to: sky.picture.pixels.count, by: 4).map { sky.picture.pixels[$0] }
        #expect(alpha.contains { $0 < 255 } && alpha.allSatisfy { Double($0) >= StageTokens.backdropOpacity * 255 - 1 })
        let solid = try #require(theatre.backdrop(Self.area).sky)
        #expect(stride(from: 3, to: solid.picture.pixels.count, by: 4).allSatisfy { solid.picture.pixels[$0] == 255 })
    }

    @Test("終わりの場面は，最後まで動いてから閉じ，押すとすぐ閉じる", arguments: [false, true])
    func ending(tour: Bool) throws {
        func close(_ theatre: StageTheatre, _ now: Double) { if tour { theatre.farewell(now) } else { theatre.finish(StagePoint(1100, 8), now) } }
        let theatre = StageTheatre(faces: try faces(), seed: 5, isCalm: false)
        theatre.settle(.done)
        #expect(theatre.backdropOpacity(isSheer: true) == StageTokens.backdropOpacity && theatre.backdropOpacity(isSheer: false) == 1)
        close(theatre, 0)
        let now = run(theatre, from: 0, for: 2600)
        #expect(theatre.phase == .ending && theatre.backdropOpacity(isSheer: true) < StageTokens.backdropOpacity)
        _ = run(theatre, from: now, for: 3000)
        #expect(theatre.phase == .closed && theatre.backdropOpacity(isSheer: true) == 0)
        let other = StageTheatre(faces: try faces(), seed: 5, isCalm: false)
        other.settle(.done)
        close(other, 0)
        other.hurry(run(other, from: 0, for: 300))
        #expect(other.phase == .closed)
    }

    @Test("終わりの案内は，動きを飛ばしても減らしても見せる", arguments: [false, true])
    func hint(isCalm: Bool) throws {
        let theatre = StageTheatre(faces: try faces(), seed: 7, isCalm: isCalm)
        theatre.settle(.done)
        theatre.finish(StagePoint(1100, 8), 0)
        theatre.announce("機能の紹介は、設定の「情報」から見られます")
        #expect(theatre.phase == .ending)
        let now = run(theatre, from: 0, for: 300)
        // 1 回目は動きを飛ばして案内だけにし，次に押すと閉じる
        theatre.hurry(now)
        if !isCalm {
            #expect(theatre.phase == .ending && theatre.backdropOpacity(isSheer: true) == 0)
            theatre.hurry(now)
        }
        #expect(theatre.phase == .closed)
    }

    @Test("機能の紹介の絵と文を描ける．絵を見せているあいだは動き続ける")
    func demos() throws {
        let guide = try OnboardingGuide.load(), theatre = StageTheatre(faces: try faces(), seed: 7, isCalm: false), canvas = Counter()
        var now = 0.0, painted: Set<String> = []
        for (index, page) in guide.pages.enumerated() where guide.stageScene(of: index).layout != nil {
            theatre.settle(guide.stageScene(of: index))
            for (number, frame) in OnboardingPlayer(page: page, pace: .init(keystroke: 95, press: 380, hold: 900, lead: 200, meter: 150)).frames({ _ in nil }).enumerated() {
                guard let art = StageArt(frame, guide: guide) else { continue }
                painted.insert(frame.panelKind ?? "")
                theatre.show(StageDemo(art: art, camera: .init(scale: 1, x: 0, y: 0), frame: number, textChange: 0, commitChange: 0), restarts: number == 0, now)
                now = run(theatre, from: now, for: 200)
                #expect(theatre.isLively)
                theatre.paint(canvas, StageRect(0, 0, 1200, 760))
            }
        }
        #expect(painted == ["ai", "hand", "game", "privacy", "sync", "calcapp"])
        #expect(canvas.shapes > 1000 && !canvas.isBroken)
    }

    @Test("視差効果を減らす設定では，動かさずに落ち着いた形を見せる")
    func calm() throws {
        let theatre = StageTheatre(faces: try faces(), seed: 3, isCalm: true)
        theatre.start(0)
        #expect(theatre.phase == .open && !theatre.isLively)
        theatre.go(.done, StageFacts(), 10)
        #expect(theatre.scene == .done && theatre.rest == nil)
        theatre.finish(StagePoint(0, 0), 20)
        #expect(theatre.phase == .closed)
    }

    @Test("始まりの場面は，押すと飛ばせる")
    func hurry() throws {
        let theatre = StageTheatre(faces: try faces(), seed: 9, isCalm: false)
        theatre.start(0)
        let now = run(theatre, from: 0, for: 400)
        theatre.hurry(now)
        _ = run(theatre, from: now, for: 1600)
        #expect(theatre.phase == .open)
    }

    @Test("書体に，画面で見せる字がすべてある．絵文字や矢印は OS の書体で描く")
    func glyphs() throws {
        let faces = try faces()
        let source = try String(contentsOf: Self.root.appendingPathComponent("design/onboarding/pages.json"), encoding: .utf8)
        let names = source.unicodeScalars.filter { (0x3041...0x30FF).contains($0.value) || (0x21...0x7E).contains($0.value) }
        for scalar in Set(names) where scalar.value != 0x3099 && scalar.value != 0x309A { #expect(faces.bold.glyph(Character(scalar)) != nil, "\(scalar)") }
        #expect(StageFace([]) == nil && StageFace([UInt8](repeating: 0, count: 64)) == nil)
    }
}
