import Foundation

/// 旧暦(天保暦のしくみ)の日付と六曜．日本の時刻(UTC+9)の日で，朔(新月)の日を 1 日とし，中気の入り方で月の番号と閏月を決める．
/// OS の暦には頼らない(OS に入っているのは中国の時刻の暦で，日本の旧暦と 1 日ずれる年がある)
public enum LunarCalendar {
    public struct LunarDate: Sendable, Equatable {
        public var month: Int
        public var day: Int
        public var isLeapMonth: Bool
    }

    /// 式の誤差が日付に出ないとみなす年
    public static let years = 1900...2099

    private static let names = ["大安", "赤口", "先勝", "友引", "先負", "仏滅"]

    /// 六曜．旧暦の月と日の和で決まる．years の外の年は nil
    public static func rokuyo(on date: CalendarDate) -> String? {
        lunarDate(on: date).map { names[($0.month + $0.day) % names.count] }
    }

    public static func lunarDate(on date: CalendarDate) -> LunarDate? {
        guard years.contains(date.year) else { return nil }
        let day = CalendarDate.days(year: date.year, month: date.month, day: date.day)
        let moon = newMoon(onOrBefore: day)
        // 冬至のある月を 11 月とし，次の冬至の月までに 13 か月あれば，中気の入らない最初の月を閏月にする
        let solstice = newMoon(onOrBefore: winterSolstice(year: date.year))
        let first = moon < solstice ? newMoon(onOrBefore: winterSolstice(year: date.year - 1)) : solstice
        let next = moon < solstice ? solstice : newMoon(onOrBefore: winterSolstice(year: date.year + 1))
        var leap = Int.max
        if next - first == 13 {
            leap = (1...12).first { index in
                let start = solarLongitude(atStartOf: newMoonDay(first + index)), end = solarLongitude(atStartOf: newMoonDay(first + index + 1))
                return (start / 30).rounded(.down) == (end / 30).rounded(.down)
            } ?? .max
        }
        let index = moon - first
        return LunarDate(month: (10 + index - (index >= leap ? 1 : 0)) % 12 + 1, day: day - newMoonDay(moon) + 1, isLeapMonth: index == leap)
    }

    // MARK: - 朔と太陽の位置．どれも時刻の誤差は数分から十数分で，日の境目のごく近くのほかは日付に出ない

    /// 1970 年 1 月 1 日 0 時(UTC)のユリウス日と，その日から 2000 年 1 月 1 日までの日数
    private static let epoch = 2_440_587.5
    private static let daysTo2000 = 10_957.0
    /// 日本の時刻と UTC の差(日)
    private static let japan = 9.0 / 24
    /// 朔望月の長さの平均(日)
    private static let synodicMonth = 29.530588861

    /// 地球の自転の遅れ(力学時と世界時の差．日)
    private static func timeDifference(atDay day: Double) -> Double {
        let years = (day - daysTo2000) / 365.25
        return (62.92 + 0.32217 * years + 0.005589 * years * years) / 86_400
    }

    /// day の日か，その前で最も近い朔の番号(2000 年 1 月 6 日の朔を 0 とする)
    private static func newMoon(onOrBefore day: Int) -> Int {
        var number = Int(((Double(day) - daysTo2000 - 5.6) / synodicMonth).rounded(.down)) - 1
        while newMoonDay(number + 1) <= day { number += 1 }
        return number
    }

    /// 朔の日(1970 年 1 月 1 日からの日数．日本の時刻)
    private static func newMoonDay(_ number: Int) -> Int {
        let k = Double(number), t = k / 1236.85
        let e = 1 - 0.002516 * t - 0.0000074 * t * t
        let sun = radians(2.5534 + 29.10535670 * k - 0.0000014 * t * t)
        let moon = radians(201.5643 + 385.81693528 * k + 0.0107582 * t * t)
        let latitude = radians(160.7108 + 390.67050284 * k - 0.0016118 * t * t)
        let node = radians(124.7746 - 1.56375588 * k + 0.0020672 * t * t)
        let terms: [(Double, Double)] = [
            (-0.40720, moon), (0.17241 * e, sun), (0.01608, 2 * moon), (0.01039, 2 * latitude), (0.00739 * e, moon - sun), (-0.00514 * e, moon + sun),
            (0.00208 * e * e, 2 * sun), (-0.00111, moon - 2 * latitude), (-0.00057, moon + 2 * latitude), (0.00056 * e, 2 * moon + sun),
            (-0.00042, 3 * moon), (0.00042 * e, sun + 2 * latitude), (0.00038 * e, sun - 2 * latitude), (-0.00024 * e, 2 * moon - sun), (-0.00017, node),
            (0.000325, radians(299.77 + 0.107408 * k)), (0.000165, radians(251.88 + 0.016321 * k)), (0.000164, radians(251.83 + 26.651886 * k)),
            (0.000126, radians(349.42 + 36.412478 * k)), (0.000110, radians(84.66 + 18.206239 * k)),
        ]
        let mean = 2_451_550.09766 + synodicMonth * k + 0.00015437 * t * t
        let day = terms.reduce(mean) { $0 + $1.0 * sin($1.1) } - epoch
        return Int((day - timeDifference(atDay: day) + japan).rounded(.down))
    }

    /// その日の 0 時(日本の時刻)の太陽の黄経(度)．0 が春分，270 が冬至
    private static func solarLongitude(atStartOf day: Int) -> Double {
        let dynamical = Double(day) - japan + timeDifference(atDay: Double(day))
        let t = (dynamical + epoch - 2_451_545) / 36_525
        let anomaly = radians(357.52911 + 35_999.05029 * t - 0.0001537 * t * t)
        let center = (1.914602 - 0.004817 * t) * sin(anomaly) + (0.019993 - 0.000101 * t) * sin(2 * anomaly) + 0.000289 * sin(3 * anomaly)
        let node = radians(125.04 - 1934.136 * t)
        let longitude = 280.46646 + 36_000.76983 * t + 0.0003032 * t * t + center - 0.00569 - 0.00478 * sin(node)
        let turned = longitude.truncatingRemainder(dividingBy: 360)
        return turned < 0 ? turned + 360 : turned
    }

    private static func winterSolstice(year: Int) -> Int {
        var day = CalendarDate.days(year: year, month: 12, day: 20)
        while solarLongitude(atStartOf: day + 1) < 270 { day += 1 }
        return day
    }

    private static func radians(_ degrees: Double) -> Double { degrees * .pi / 180 }
}
