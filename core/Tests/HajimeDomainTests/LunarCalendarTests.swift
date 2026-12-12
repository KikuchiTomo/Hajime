import Testing
@testable import HajimeDomain

@Suite("旧暦と六曜")
struct LunarCalendarTests {
    private func date(_ year: Int, _ month: Int, _ day: Int) -> CalendarDate { CalendarDate(year: year, month: month, day: day, weekday: 1) }

    @Test("旧暦の元日は 1 月 1 日で，六曜は先勝．日本と中国で 1 日ずれる年(2027・2028)も日本の日にする", arguments: [
        (2020, 1, 25), (2021, 2, 12), (2022, 2, 1), (2023, 1, 22), (2024, 2, 10), (2025, 1, 29), (2026, 2, 17), (2027, 2, 7), (2028, 1, 27),
        (2029, 2, 13), (2030, 2, 3), (2033, 1, 31), (2034, 2, 19),
    ])
    func newYear(year: Int, month: Int, day: Int) {
        #expect(LunarCalendar.lunarDate(on: date(year, month, day)) == .init(month: 1, day: 1, isLeapMonth: false))
        #expect(LunarCalendar.rokuyo(on: date(year, month, day)) == "先勝")
    }

    @Test("閏月は前の月と同じ番号にする", arguments: [(2023, 3, 22, 2), (2025, 7, 25, 6), (2028, 6, 23, 5), (2033, 12, 22, 11)])
    func leapMonths(year: Int, month: Int, day: Int, expected: Int) {
        #expect(LunarCalendar.lunarDate(on: date(year, month, day)) == .init(month: expected, day: 1, isLeapMonth: true))
    }

    @Test("同じ月の中では六曜が 1 日ずつ進む．式の合わない年は出さない")
    func rokuyo() {
        #expect((1...6).map { LunarCalendar.rokuyo(on: date(2026, 1, $0)) } == ["大安", "赤口", "先勝", "友引", "先負", "仏滅"])
        #expect(LunarCalendar.rokuyo(on: date(2100, 1, 1)) == nil)
        #expect(LunarCalendar.rokuyo(on: date(1899, 12, 31)) == nil)
    }

    @Test("「ろくよう」「あしたのろくよう」で，その日の六曜を候補にする")
    func reading() {
        let day = { (offset: Int) in self.date(2026, 1, 1 + offset) }
        #expect(DateExpressions.candidates(for: "ろくよう", now: day(0), day: day) == ["大安", "1月1日(大安)"])
        #expect(DateExpressions.candidates(for: "あしたのろくよう", now: day(0), day: day) == ["赤口", "1月2日(赤口)"])
    }
}
