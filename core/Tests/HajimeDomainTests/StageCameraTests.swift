@testable import HajimeDomain
import Testing

@Suite("機能の紹介の実演を写すカメラ")
struct StageCameraTests {
    private let drawing = StageCamera(scale: 1.3, x: 0, y: 0)
    private let text = StageRect(36, 108, 90, 22)
    private let both = StageRect(24, 108, 260, 240)

    @Test("ウィンドウが閉じたら，結果に寄る")
    func returnsToLine() {
        let cameras = StageCamera.plan([(.line(nil), 500), (.line(text), 900), (.window(both), 1500), (.line(text), 1700)], layout: .open, drawing: drawing)
        #expect(cameras[0] == cameras[1] && cameras[1] == cameras[3])
        #expect(cameras[1].scale > cameras[2].scale * 2)
        // 文とウィンドウは，使える範囲に収まる
        let camera = cameras[2], room = StageCamera.room(.open)
        #expect(both.x * camera.scale + camera.x >= room.x - 0.1 && both.maxY * camera.scale + camera.y <= room.maxY + 0.1)
    }

    @Test("次の変換がすぐ続くときは，寄り直さない", arguments: [(1200.0, true), (4000, false)])
    func staysForNext(pause: Double, stays: Bool) {
        let cameras = StageCamera.plan([(.window(both), 900), (.line(text), pause), (.window(both), 900), (.line(text), 900)], layout: .left, drawing: drawing)
        #expect((cameras[1] == cameras[0]) == stays && cameras[3] != cameras[0])
    }

    @Test("絵は，決まった場所に描く")
    func drawings() {
        #expect(StageCamera.plan([(.line(nil), 1), (.drawing, 1)], layout: .right, drawing: drawing) == [drawing, drawing])
    }
}
