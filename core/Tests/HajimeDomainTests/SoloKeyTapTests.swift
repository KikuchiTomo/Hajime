import Testing
@testable import HajimeDomain

@Suite("単独で押した修飾キー")
struct SoloKeyTapTests {
    @Test("R-09: ほかのキーと組み合わせずに，短く押して離したときだけ単独とみなす")
    func taps() {
        var tap = SoloKeyTap()
        let limit = UInt32(DefaultSettings.soloKeyMilliseconds)
        tap.press(.leftOption, at: 1000)
        #expect(tap.release(.leftOption, at: 1000 + limit))
        tap.press(.leftOption, at: 3000)
        #expect(!tap.release(.leftOption, at: 3001 + limit))
        tap.press(.leftOption, at: 5000)
        tap.interrupt()
        #expect(!tap.release(.leftOption, at: 5100))
        // 左右を一緒に押した
        tap.press(.leftCommand, at: 6000)
        tap.press(.rightCommand, at: 6010)
        #expect(!tap.release(.rightCommand, at: 6020))
        #expect(!tap.release(.leftCommand, at: 6030))
        // 入力メソッドに届かないキー(⌘C)を挟んだ
        tap.press(.leftCommand, at: 7000, activity: 10)
        #expect(!tap.release(.leftCommand, at: 7100, activity: 11))
        // 時刻が一周しても測れる
        tap.press(.rightOption, at: .max - 10)
        #expect(tap.release(.rightOption, at: 50))
    }
}
