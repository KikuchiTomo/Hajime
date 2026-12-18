import HajimeDomain
import Testing

@Suite("分岐図の縮め方の遅延")
struct BranchShrinkHoldTests {
    private static let curve = CubicBezier(x1: 0.215, y1: 0.61, x2: 0.355, y2: 1)
    private static let big = BranchExtent(width: 300, height: 200, top: 60)
    private static let small = BranchExtent(width: 240, height: 120, top: 40)

    private static func floor(_ hold: inout BranchShrinkHold, _ natural: BranchExtent, at now: Double, delay: Double = 3,
                              animates: Bool = true) -> BranchExtent {
        hold.floor(natural: natural, now: now, delay: delay, duration: 0.25, curve: curve, animates: animates)
    }

    @Test("小さくなっても待つあいだは大きいほうを保ち，大きくなる分はすぐ反映する")
    func holdsAndGrows() {
        var hold = BranchShrinkHold()
        #expect(Self.floor(&hold, Self.big, at: 0) == Self.big)
        #expect(Self.floor(&hold, Self.small, at: 1) == Self.big)
        // 幅だけ大きくなる: 幅はすぐ，高さと位置は保つ
        let wide = BranchExtent(width: 400, height: 100, top: 40)
        #expect(Self.floor(&hold, wide, at: 2) == BranchExtent(width: 400, height: 200, top: 60))
    }

    @Test("最後の操作から待つ時間が過ぎたら動かし，終わったら新しい大きさになる")
    func glidesAfterDelay() {
        var hold = BranchShrinkHold()
        _ = Self.floor(&hold, Self.big, at: 0)
        _ = Self.floor(&hold, Self.small, at: 1)
        hold.touch(at: 1)
        #expect(hold.wake(at: 2, delay: 3) == .after(seconds: 2))
        #expect(Self.floor(&hold, Self.small, at: 3.9) == Self.big)
        #expect(Self.floor(&hold, Self.small, at: 4) == Self.big)
        #expect(hold.wake(at: 4, delay: 3) == .frame)
        let middle = Self.floor(&hold, Self.small, at: 4.1)
        #expect(middle.width < 300 && middle.width > 240)
        #expect(Self.floor(&hold, Self.small, at: 4.25) == Self.small)
        #expect(hold.wake(at: 4.25, delay: 3) == .none)
    }

    @Test("動いている途中の操作は，その時点の大きさから保ち直す")
    func touchDuringGlide() {
        var hold = BranchShrinkHold()
        _ = Self.floor(&hold, Self.big, at: 0)
        _ = Self.floor(&hold, Self.small, at: 3)
        let middle = Self.floor(&hold, Self.small, at: 3.1)
        hold.touch(at: 3.1)
        #expect(Self.floor(&hold, Self.small, at: 3.2) == middle)
    }

    @Test("待つ時間が 0 なら保たない．動かさない設定では待ったあとすぐ切り替える")
    func zeroDelayAndNoAnimation() {
        var hold = BranchShrinkHold()
        _ = Self.floor(&hold, Self.big, at: 0, delay: 0)
        #expect(Self.floor(&hold, Self.small, at: 0.1, delay: 0) == Self.small)
        var still = BranchShrinkHold()
        _ = Self.floor(&still, Self.big, at: 0, animates: false)
        #expect(Self.floor(&still, Self.small, at: 1, animates: false) == Self.big)
        #expect(Self.floor(&still, Self.small, at: 3, animates: false) == Self.small)
    }

    @Test("リセットで保っていた大きさを捨てる")
    func reset() {
        var hold = BranchShrinkHold()
        _ = Self.floor(&hold, Self.big, at: 0)
        hold.reset()
        #expect(Self.floor(&hold, Self.small, at: 1) == Self.small)
    }

    @Test("曲線は始まりと終わりで 0 と 1 になり，途中で先へ進む")
    func curve() {
        #expect(abs(Self.curve.progress(at: 0)) < 1e-9)
        #expect(abs(Self.curve.progress(at: 1) - 1) < 1e-9)
        #expect(Self.curve.progress(at: 0.5) > 0.5)
    }
}
