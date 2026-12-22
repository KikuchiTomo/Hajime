import Foundation

/// 16 進数・2 進数・8 進数と，色の値(#FF8800)の書き換え．
/// 「0xff」「#ff8800」のように打ったものと，「255じゅうろくしんすう」のように数と進数の読みを続けたものを読む
public enum CodeValue {
    /// 日本語のモードで打ったキーの並びが，数や色の値の形か．形がそろったら，かなにせず打ったとおりに入れるのに使う．
    /// - 16 進数: 「0x」のあとに 16 進の数字が 1 つ以上
    /// - 色の値: 「#」のあとに 16 進の数字が 3〜8 つ．5 つと 7 つは，6 つと 8 つに打ち足す途中として見分ける
    /// - 数字の混ざる英字の名前: 「utf8」「web3」「a1b2c3」のように，英字のまとまりが 3 字までで，子音のすぐあとに数字があるもの(isMixedName)
    /// - Parameter readsAsKana: 打ったキーがすべてかなになっているか．「#dabada」(だばだ)「#10dai」のように，ふつうの語のタグとも読めるものは見分けない
    public static func isTypedCode(_ typed: String, readsAsKana: Bool) -> Bool {
        let keys = typed.lowercased()
        if keys.hasPrefix("0x") { return (3...18).contains(keys.count) && keys.dropFirst(2).allSatisfy(\.isHexDigit) }
        guard keys.hasPrefix("#") else { return !readsAsKana && isMixedName(keys) }
        let digits = keys.dropFirst()
        guard (3...8).contains(digits.count), digits.allSatisfy(\.isHexDigit) else { return false }
        return !readsAsKana || (digits.count >= 6 && digits.contains(where: \.isNumber))
    }

    /// 色の値の長さの上限(「#」と，不透明度を含む 8 けた)
    public static let maximumColorLength = 9

    /// 色の値の形で打ったとおりに入れた並び(typed)に，形に合わない文字を続けたときの，色の値の部分の長さ(「#」を含む)．色の値とみなさなければ nil
    /// - 数字が無いもの(「#feedb」+「l」)は，英単語や日本語のタグの途中だったとみなす
    /// - 7〜8 つのもの(「#ff8800de」+「s」)は，6 つの色の値に日本語を続けたとみなす
    public static func colorLength(in typed: String) -> Int? {
        let digits = typed.dropFirst()
        guard typed.hasPrefix("#"), digits.contains(where: \.isNumber) else { return nil }
        return 1 + (digits.count > 6 ? 6 : digits.count)
    }

    /// 数字で終わる「utf8」「a1b2」の形か．「きょうはv2」のように日本語のあとに続けた名前は，英字のまとまりが長くなるので含めない
    private static func isMixedName(_ keys: String) -> Bool {
        guard let last = keys.last, last.isNumber, let first = keys.first, first.isLetter,
              keys.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return false }
        let letters = keys.split(whereSeparator: \.isNumber)
        // 「n」は「ん」(本3冊)なので，子音とみなさない
        guard letters.allSatisfy({ $0.count <= maximumMixedNameLetters }), let end = letters.last?.last else { return false }
        return !"aiueon".contains(end)
    }

    /// 数字の混ざる英字の名前とみなす，英字のまとまりの長さの上限(「utf8」「arm64」)
    private static let maximumMixedNameLetters = 3

    public static func candidates(for reading: String) -> [String] {
        let half = KanaWidth.halfwidthASCII(from: reading)
        if half.hasPrefix("#") { return color(String(half.dropFirst())) }
        if half.lowercased().hasPrefix("0x"), let value = Int(half.dropFirst(2), radix: 16) {
            return [String(value), binary(value), octal(value)]
        }
        if half.lowercased().hasPrefix("0b"), let value = Int(half.dropFirst(2), radix: 2) {
            return [String(value), hexadecimal(value)]
        }
        for (names, convert) in bases {
            guard let name = names.first(where: { half.hasSuffix($0) }), let value = Int(half.dropLast(name.count)), value >= 0 else { continue }
            return convert(value)
        }
        return []
    }

    private static let bases: [(names: [String], convert: @Sendable (Int) -> [String])] = [
        (["じゅうろくしんすう", "じゅうろくしん"], { [hexadecimal($0), String($0, radix: 16, uppercase: true)] }),
        (["にしんすう", "にしん"], { [binary($0), String($0, radix: 2)] }),
        (["はっしんすう", "はっしん"], { [octal($0), String($0, radix: 8)] }),
    ]

    private static func hexadecimal(_ value: Int) -> String { "0x" + String(value, radix: 16, uppercase: true) }
    private static func binary(_ value: Int) -> String { "0b" + String(value, radix: 2) }
    private static func octal(_ value: Int) -> String { "0o" + String(value, radix: 8) }

    /// 3・6・8 桁(8 桁は後ろの 2 桁が不透明度)の色の値を，rgb と hsl の書き方と，大文字・小文字を替えた書き方にする
    private static func color(_ digits: String) -> [String] {
        let full = digits.count == 3 ? digits.map { "\($0)\($0)" }.joined() : digits
        guard full.count == 6 || full.count == 8, full.allSatisfy(\.isHexDigit), let value = Int(full, radix: 16) else { return [] }
        let hasAlpha = full.count == 8
        let rgb = hasAlpha ? value >> 8 : value
        let (red, green, blue) = (rgb >> 16 & 0xFF, rgb >> 8 & 0xFF, rgb & 0xFF)
        let alpha = Double(value & 0xFF) / 255
        let (hue, saturation, lightness) = hsl(red, green, blue)
        let opacity = UnitConversion.format((alpha * 100).rounded() / 100)
        let other = digits == digits.uppercased() ? digits.lowercased() : digits.uppercased()
        return [
            hasAlpha ? "rgba(\(red), \(green), \(blue), \(opacity))" : "rgb(\(red), \(green), \(blue))",
            hasAlpha ? "hsla(\(hue), \(saturation)%, \(lightness)%, \(opacity))" : "hsl(\(hue), \(saturation)%, \(lightness)%)",
        ] + (other == digits ? [] : ["#" + other])
    }

    private static func hsl(_ red: Int, _ green: Int, _ blue: Int) -> (Int, Int, Int) {
        let (r, g, b) = (Double(red) / 255, Double(green) / 255, Double(blue) / 255)
        let high = max(r, g, b), low = min(r, g, b), range = high - low
        let lightness = (high + low) / 2
        guard range > 0 else { return (0, 0, Int((lightness * 100).rounded())) }
        let saturation = range / (1 - abs(2 * lightness - 1))
        let sector = high == r ? (g - b) / range : high == g ? (b - r) / range + 2 : (r - g) / range + 4
        let hue = (sector * 60 + 360).truncatingRemainder(dividingBy: 360)
        return (Int(hue.rounded()) % 360, Int((saturation * 100).rounded()), Int((lightness * 100).rounded()))
    }
}
