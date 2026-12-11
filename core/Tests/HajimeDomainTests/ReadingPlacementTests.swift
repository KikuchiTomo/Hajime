import HajimeDomain
import Testing

@Suite("読みのウィンドウの位置")
struct ReadingPlacementTests {
    private static let screen = Rect(x: 0, y: 0, width: 1000, height: 800)
    private static let size = Rect(x: 0, y: 0, width: 160, height: 22)
    private static let gap = 4.0

    private static func origin(line: Rect, occupied: [Rect] = [], size: Rect = size) -> (x: Double, y: Double)? {
        ReadingPlacement.origin(line: line, size: size, screen: screen, gap: gap, occupied: occupied)
    }

    private static func frame(_ origin: (x: Double, y: Double)?) -> Rect? {
        origin.map { Rect(x: $0.x, y: $0.y, width: size.width, height: size.height) }
    }

    private static func overlaps(_ first: Rect, _ second: Rect) -> Bool {
        first.x < second.maxX && second.x < first.maxX && first.y < second.maxY && second.y < first.maxY
    }

    @Test("組み立て中の文字の行のすぐ上に，行の頭と左をそろえて置く")
    func aboveLine() throws {
        let line = Rect(x: 300, y: 400, width: 120, height: 20)
        let origin = try #require(Self.origin(line: line))
        #expect(origin.x == line.x)
        #expect(origin.y == line.maxY + Self.gap)
    }

    @Test("候補のウィンドウが行の下にあるときは，そのまま行の上に置く")
    func candidatesBelow() throws {
        let line = Rect(x: 300, y: 400, width: 120, height: 20)
        let candidates = Rect(x: 300, y: 196, width: 240, height: 200)
        let origin = try #require(Self.origin(line: line, occupied: [candidates]))
        #expect(origin.y == line.maxY + Self.gap)
    }

    @Test("候補のウィンドウを行の上に出しているときは，空いている行の下に置く")
    func candidatesAbove() throws {
        let line = Rect(x: 300, y: 60, width: 120, height: 20)
        let candidates = Rect(x: 300, y: 84, width: 240, height: 200)
        let origin = try #require(Self.origin(line: line, occupied: [candidates]))
        #expect(origin.y == line.y - Self.gap - Self.size.height)
        #expect(!Self.overlaps(try #require(Self.frame(origin)), candidates))
    }

    @Test("行の上にモード表示があり，行の下に候補のウィンドウがあるときは，モード表示のさらに上に置く")
    func stacksAboveIndicator() throws {
        let line = Rect(x: 300, y: 400, width: 120, height: 20)
        let indicator = Rect(x: 300, y: 424, width: 32, height: 32)
        let candidates = Rect(x: 300, y: 196, width: 240, height: 200)
        let origin = try #require(Self.origin(line: line, occupied: [indicator, candidates]))
        #expect(origin.y == indicator.maxY + Self.gap)
    }

    @Test("画面の上に入らないときは行の下に置き，下のウィンドウがあればそのさらに下に置く")
    func noRoomAbove() throws {
        let line = Rect(x: 300, y: 780, width: 120, height: 20)
        #expect(try #require(Self.origin(line: line)).y == line.y - Self.gap - Self.size.height)
        let candidates = Rect(x: 300, y: 576, width: 240, height: 200)
        let origin = try #require(Self.origin(line: line, occupied: [candidates]))
        #expect(origin.y == candidates.y - Self.gap - Self.size.height)
    }

    @Test("画面の右からはみ出すときは左へ寄せる(行には重ねない)")
    func clampsToScreen() throws {
        let line = Rect(x: 950, y: 400, width: 40, height: 20)
        let origin = try #require(Self.origin(line: line))
        #expect(origin.x == Self.screen.maxX - Self.size.width)
        #expect(origin.y >= line.maxY)
        let left = try #require(Self.origin(line: Rect(x: -20, y: 400, width: 40, height: 20)))
        #expect(left.x == Self.screen.x)
    }

    @Test("どの置き方でも，ほかのウィンドウにも行にも重ならず，画面の中に収まる．置けなければ出さない")
    func neverOverlaps() throws {
        for lineY in stride(from: 0.0, through: 780.0, by: 20.0) {
            for lineX in [0.0, 300.0, 900.0] {
                let line = Rect(x: lineX, y: lineY, width: 90, height: 20)
                let layouts: [[Rect]] = [
                    [],
                    [Rect(x: lineX, y: lineY - 4 - 200, width: 240, height: 200)],
                    [Rect(x: lineX, y: lineY + 24, width: 240, height: 200)],
                    [Rect(x: lineX, y: lineY + 24, width: 32, height: 32), Rect(x: lineX, y: lineY - 4 - 200, width: 240, height: 200),
                     Rect(x: lineX + 98, y: lineY - 4, width: 120, height: 28)],
                ]
                for occupied in layouts {
                    guard let frame = Self.frame(Self.origin(line: line, occupied: occupied)) else { continue }
                    #expect(!Self.overlaps(frame, line))
                    for other in occupied { #expect(!Self.overlaps(frame, other)) }
                    #expect(frame.x >= Self.screen.x && frame.maxX <= Self.screen.maxX)
                    #expect(frame.y >= Self.screen.y && frame.maxY <= Self.screen.maxY)
                }
            }
        }
        // 上も下もふさがっていて，その先も画面の外なら出さない
        let line = Rect(x: 300, y: 390, width: 120, height: 20)
        let occupied = [Rect(x: 0, y: 414, width: 1000, height: 386), Rect(x: 0, y: 0, width: 1000, height: 386)]
        #expect(Self.origin(line: line, occupied: occupied) == nil)
        // 画面より大きいウィンドウは出さない
        #expect(Self.origin(line: line, size: Rect(x: 0, y: 0, width: 1200, height: 22)) == nil)
    }
}
