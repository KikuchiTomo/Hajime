/// 半精度(IEEE 754 binary16)と単精度の変換．
///
/// Swift の Float16 は Intel の Mac で使えないので，ビットの操作で変換する．
/// 単精度から半精度へは，最も近い値に丸め，ちょうど中間なら偶数に寄せる(F16C の vcvtps2ph と同じ)．
enum HalfPrecision {
    /// 半精度のビットを単精度にする(正確．丸めは起きない)
    @inline(__always)
    static func float(_ half: UInt16) -> Float {
        let sign = UInt32(half & 0x8000) << 16
        let exponent = UInt32(half >> 10) & 0x1F
        let mantissa = UInt32(half & 0x3FF)
        if exponent == 0 {
            if mantissa == 0 { return Float(bitPattern: sign) }
            // 非正規化数: 仮数 × 2^-24
            let magnitude = Float(mantissa) * Float(bitPattern: 0x3380_0000)
            return sign == 0 ? magnitude : -magnitude
        }
        if exponent == 0x1F {
            return Float(bitPattern: sign | 0x7F80_0000 | (mantissa << 13))
        }
        return Float(bitPattern: sign | ((exponent + 112) << 23) | (mantissa << 13))
    }

    /// 単精度を半精度のビットにする(最も近い値へ，中間は偶数へ)
    @inline(__always)
    static func half(_ value: Float) -> UInt16 {
        var bits = value.bitPattern
        let sign = bits & 0x8000_0000
        bits ^= sign
        let result: UInt32
        if bits >= 0x4780_0000 {
            // 半精度の範囲を超える(無限大か NaN)
            result = bits > 0x7F80_0000 ? 0x7E00 : 0x7C00
        } else if bits < 0x3880_0000 {
            // 非正規化数か 0: 足して桁をそろえ，浮動小数点の加算の丸め(偶数への丸め)を使う
            let magic: UInt32 = 0x3F00_0000
            let sum = Float(bitPattern: bits) + Float(bitPattern: magic)
            result = sum.bitPattern &- magic
        } else {
            let odd = (bits >> 13) & 1
            var rounded = bits &+ 0xC800_0FFF
            rounded = rounded &+ odd
            result = rounded >> 13
        }
        return UInt16(truncatingIfNeeded: result | (sign >> 16))
    }

    /// 単精度を半精度の精度に丸めた値(半精度に入れて出したのと同じ)
    @inline(__always)
    static func rounded(_ value: Float) -> Float {
        float(half(value))
    }
}
