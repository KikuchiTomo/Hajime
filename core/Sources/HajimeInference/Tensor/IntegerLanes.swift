/// SIMD の部品．
///
/// Swift の SIMD の型の変換(init(truncatingIfNeeded:) など)は総称の実装になり，1 要素ずつの遅いコードになる．
/// そこで，幅の同じ型どうしの計算とビットの読み替えだけで書く
enum IntegerLanes {
    /// 32 ビットの整数を単精度にする(絶対値が 2^22 より小さいときに正確)．総称の変換を避けるため，足して読み替える
    @inline(__always)
    static func exactFloat(_ value: SIMD8<Int32>) -> SIMD8<Float> {
        let biased = value &+ SIMD8<Int32>(repeating: 0x4B40_0000)
        return unsafeBitCast(biased, to: SIMD8<Float>.self) - SIMD8<Float>(repeating: 12_582_912)
    }

    /// 8 レーンの整数の和
    @inline(__always)
    static func sum(_ value: SIMD8<Int32>) -> Int32 {
        let half = value.lowHalf &+ value.highHalf
        let quarter = half.lowHalf &+ half.highHalf
        return quarter[0] &+ quarter[1]
    }

    /// 8 レーンの単精度の和(ggml の hsum_float_8 と同じ順: ((0+4)+(2+6)) + ((1+5)+(3+7)))
    @inline(__always)
    static func sum(_ value: SIMD8<Float>) -> Float {
        let half = value.lowHalf + value.highHalf
        let quarter = half.lowHalf + half.highHalf
        return quarter[0] + quarter[1]
    }
}
