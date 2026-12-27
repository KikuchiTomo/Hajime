/// KV のキャッシュの半精度を，8 個ずつの SIMD で扱う部品．
///
/// 半精度 16 個(32 バイト)を 32 ビットの 8 レーンとして読み，下位の 16 ビット(偶数番)と上位の 16 ビット(奇数番)に分けて単精度にする．
/// 掛け算や足し算は要素ごとなので，偶数番・奇数番に分けたまま計算し，最後に並べ直す．
/// 無限大と NaN は扱わない(注意の計算に出てこない)．
enum HalfLanes {
    /// 2^112(半精度の指数を単精度の指数に直す)
    private static let exponentShift = Float(bitPattern: 0x7780_0000)

    @inline(__always)
    static func floats(_ halves: SIMD8<UInt32>) -> SIMD8<Float> {
        let magnitude = unsafeBitCast((halves & 0x7FFF) &<< 13, to: SIMD8<Float>.self) * SIMD8<Float>(repeating: exponentShift)
        let sign = (halves & 0x8000) &<< 16
        return unsafeBitCast(unsafeBitCast(magnitude, to: SIMD8<UInt32>.self) | sign, to: SIMD8<Float>.self)
    }

    /// 半精度 16 個を，偶数番の 8 個と奇数番の 8 個の単精度にする
    @inline(__always)
    static func load(_ pointer: UnsafePointer<UInt16>) -> (even: SIMD8<Float>, odd: SIMD8<Float>) {
        let words = UnsafeRawPointer(pointer).loadUnaligned(as: SIMD8<UInt32>.self)
        return (floats(words & 0xFFFF), floats(words &>> 16))
    }

    /// 単精度を半精度の精度に丸める(最も近い値へ，中間は偶数へ．HalfPrecision.rounded の 8 個まとめた版)．
    /// 半精度の最大(65504)を超える値は扱わない
    @inline(__always)
    static func rounded(_ value: SIMD8<Float>) -> SIMD8<Float> {
        let bits = unsafeBitCast(value, to: SIMD8<UInt32>.self)
        let sign = bits & 0x8000_0000
        let magnitude = bits & 0x7FFF_FFFF
        // 正規化数: 下の 13 ビットを偶数への丸めで落とす
        let normal = (magnitude &+ 0x0FFF &+ ((magnitude &>> 13) & 1)) & 0xFFFF_E000
        // 非正規化数(2^-14 より小さい): 2^-24 の倍数に丸める．0.5 を足して引くと，加算の丸めがその倍数への偶数への丸めになる
        let half = SIMD8<Float>(repeating: 0.5)
        let small = unsafeBitCast(unsafeBitCast(magnitude, to: SIMD8<Float>.self) + half - half, to: SIMD8<UInt32>.self)
        // SIMD の比べ(SIMDMask)は総称の遅いコードになるので，引き算の符号でマスクを作る(絶対値は 2^31 より小さい)
        let isSmall = (unsafeBitCast(magnitude, to: SIMD8<Int32>.self) &- 0x3880_0000) &>> 31
        let mask = unsafeBitCast(isSmall, to: SIMD8<UInt32>.self)
        let chosen = (small & mask) | (normal & ~mask)
        return unsafeBitCast(chosen | sign, to: SIMD8<Float>.self)
    }
}
