/// 8 個まとめた指数関数と SiLU．ggml(llama.cpp の CPU の計算．MIT)の ggml_v_expf と ggml_v_silu を書き写したもの．
///
/// llama.cpp は SwiGLU の silu と，flash attention の 64 個のタイルの softmax でこの近似を使う(libm の expf とは最後の桁が違う)．
/// 同じ値を出すため，係数と手順をそのまま使う．FMA が 1 命令で使える組み立てでは ggml の AVX2・NEON と同じく FMA で，
/// そうでなければ ggml の SSE2 と同じく掛け算と足し算を分けて計算する
enum VectorMath {
    /// a × b + c
    @inline(__always)
    private static func madd(_ a: SIMD8<Float>, _ b: SIMD8<Float>, _ c: SIMD8<Float>) -> SIMD8<Float> {
        #if arch(arm64) || HAJIME_FMA
        return c.addingProduct(a, b)
        #else
        return a * b + c
        #endif
    }

    /// c - a × b
    @inline(__always)
    private static func nmadd(_ a: SIMD8<Float>, _ b: SIMD8<Float>, _ c: SIMD8<Float>) -> SIMD8<Float> {
        #if arch(arm64) || HAJIME_FMA
        return c.addingProduct(-a, b)
        #else
        return c - a * b
        #endif
    }

    @inline(__always)
    private static func splat(_ value: Float) -> SIMD8<Float> { SIMD8<Float>(repeating: value) }

    @inline(__always)
    private static func bits(_ value: SIMD8<Float>) -> SIMD8<UInt32> { unsafeBitCast(value, to: SIMD8<UInt32>.self) }

    @inline(__always)
    private static func float(_ value: SIMD8<UInt32>) -> SIMD8<Float> { unsafeBitCast(value, to: SIMD8<Float>.self) }

    /// a > b のレーンをすべて 1 のビットにする(SIMDMask は総称の遅いコードになるので，引き算の符号で作る．a と b は 0 以上)
    @inline(__always)
    private static func greater(_ a: SIMD8<Float>, _ b: Float) -> SIMD8<UInt32> {
        // 0 以上の単精度はビットの大小と値の大小が同じ
        let difference = unsafeBitCast(bits(splat(b)), to: SIMD8<Int32>.self) &- unsafeBitCast(bits(a), to: SIMD8<Int32>.self)
        return unsafeBitCast(difference &>> 31, to: SIMD8<UInt32>.self)
    }

    /// exp(x)(ggml_v_expf)
    @inline(__always)
    static func exp(_ x: SIMD8<Float>) -> SIMD8<Float> {
        let r = splat(0x1.8p23)
        let z = madd(x, splat(0x1.715476p+0), r)
        let n = z - r
        let b = nmadd(n, splat(0x1.7f7d1cp-20), nmadd(n, splat(0x1.62e4p-1), x))
        let e = bits(z) &<< 23
        let k = float(e &+ bits(splat(1)))
        let absolute = float(bits(n) & 0x7FFF_FFFF)
        let c = greater(absolute, 126)
        let u = b * b
        let j = madd(madd(madd(splat(0x1.0e4020p-7), b, splat(0x1.573e2ep-5)), u, madd(splat(0x1.555e66p-3), b, splat(0x1.fffdb6p-2))),
                     u, splat(0x1.ffffecp-1) * b)
        let any = c.lowHalf | c.highHalf
        let anyPair = any.lowHalf | any.highHalf
        if anyPair[0] | anyPair[1] == 0 {
            return madd(j, k, k)
        }
        // n ≤ 0 のレーン: 符号のビットが立つ(負と -0)か，絶対値のビットが 0(+0)
        let negative = unsafeBitCast(unsafeBitCast(bits(n), to: SIMD8<Int32>.self) &>> 31, to: SIMD8<UInt32>.self)
        let zero = unsafeBitCast((unsafeBitCast(bits(absolute), to: SIMD8<Int32>.self) &- 1) &>> 31, to: SIMD8<UInt32>.self)
        let nonPositive = negative | zero
        let g = nonPositive & 0x8200_0000
        let s1 = float(g &+ 0x7F00_0000)
        let s2 = float(e &- g)
        let d = greater(absolute, 192)
        let large = bits(s1 * s1)
        let scaled = bits(madd(s2, j, s2) * s1)
        let normal = bits(madd(k, j, k))
        return float((d & large) | (~d & ((c & scaled) | (~c & normal))))
    }

    /// silu(x) = x / (1 + exp(-x))(ggml_v_silu)
    @inline(__always)
    static func silu(_ x: SIMD8<Float>) -> SIMD8<Float> {
        x / (splat(1) + exp(SIMD8<Float>() - x))
    }
}
