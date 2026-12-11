import HajimeDomain
import Testing

@Suite("入力先の種類の記録")
struct TargetLogTests {
    private func record(_ application: String, windowClass: String? = nil) -> TargetRecord {
        TargetRecord(application: application, windowClass: windowClass, hasContext: true, keyboardDisabled: false, emptyContext: false)
    }

    @Test("新しいものを後ろに足し，上限を超えたら古いものから捨てる")
    func keepsRecentRecords() {
        var log = TargetLog(limit: 2)
        log.record(record("a.exe"))
        log.record(record("b.exe"))
        log.record(record("c.exe"))
        #expect(log.records.map(\.application) == ["b.exe", "c.exe"])
    }

    @Test("同じ内容はいちばん新しい位置に移し，重ねて残さない．クラス名が違えば別の記録にする")
    func movesSameRecordToEnd() {
        var log = TargetLog()
        log.record(record("a.exe"))
        log.record(record("b.exe"))
        log.record(record("a.exe"))
        #expect(log.records.map(\.application) == ["b.exe", "a.exe"])
        log.record(record("a.exe", windowClass: "Window"))
        #expect(log.records.count == 3)
    }

    @Test("既定の上限は DefaultSettings の値")
    func defaultLimit() {
        var log = TargetLog()
        for index in 0..<(DefaultSettings.maximumTargetRecords + 3) { log.record(record("app\(index).exe")) }
        #expect(log.records.count == DefaultSettings.maximumTargetRecords)
    }

    @Test("クラス名は，空・長すぎる・制御文字を含むものを受け取らない")
    func windowClassValidation() {
        #expect(TargetRecord.isValidWindowClass("ApplicationFrameWindow"))
        #expect(!TargetRecord.isValidWindowClass(""))
        #expect(!TargetRecord.isValidWindowClass(String(repeating: "a", count: DefaultSettings.maximumWindowClassLength + 1)))
        #expect(TargetRecord.isValidWindowClass(String(repeating: "a", count: DefaultSettings.maximumWindowClassLength)))
        #expect(!TargetRecord.isValidWindowClass("a\u{0}b"))
        #expect(!TargetRecord.isValidWindowClass("a\nb"))
    }
}
