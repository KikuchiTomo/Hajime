/// 整数の内積の部品．
///
/// Swift の SIMD の型の変換(init(truncatingIfNeeded:) など)は総称の実装になり，1 要素ずつの遅いコードになる．
/// そこで，幅の同じ型どうしの掛け算・足し算・シフトと，ビットの読み替えだけで書く．
///
/// 32 個の要素のブロックは，16 ビットの整数 32 個にして「偶数番の 16 個，奇数番の 16 個」の順に並べておく(レーン i は要素 2i と 2i+1)．
/// 2 つのブロックの内積は，偶数どうし・奇数どうしを掛けて足し(16 ビットに収まる)，32 ビットに広げて足す．
/// 広げたあとのレーン k は，要素 4k から 4k+3 の積の和になる．
enum IntegerLanes {
    /// 1 つのブロックの要素の数
    static let blockLength = 32

    /// ブロックの中の要素 index(0..<32)の並べ替えたあとの位置
    @inline(__always)
    static func laneIndex(_ index: Int) -> Int {
        (index & 1) * 16 + (index >> 1)
    }

    /// 2 つのブロック(並べ替えた 16 ビットの整数 32 個)の積を，4 つずつ足して 8 レーンにする．
    /// 偶数番と奇数番の積の和が 16 ビットに収まること(どちらかが 8 ビットの整数の範囲で，もう一方が -127...127)を前提にする
    @inline(__always)
    static func blockProducts(_ weight: UnsafePointer<Int16>, _ activation: UnsafePointer<Int16>) -> SIMD8<Int32> {
        let we = UnsafeRawPointer(weight).loadUnaligned(as: SIMD16<Int16>.self)
        let wo = UnsafeRawPointer(weight + 16).loadUnaligned(as: SIMD16<Int16>.self)
        let ae = UnsafeRawPointer(activation).loadUnaligned(as: SIMD16<Int16>.self)
        let ao = UnsafeRawPointer(activation + 16).loadUnaligned(as: SIMD16<Int16>.self)
        return widenedPairSums(we &* ae &+ wo &* ao)
    }

    /// 並べ替えたブロック(偶数番 16 個，奇数番 16 個)を読む
    @inline(__always)
    static func loadBlock(_ pointer: UnsafePointer<Int16>) -> (even: SIMD16<Int16>, odd: SIMD16<Int16>) {
        (UnsafeRawPointer(pointer).loadUnaligned(as: SIMD16<Int16>.self), UnsafeRawPointer(pointer + 16).loadUnaligned(as: SIMD16<Int16>.self))
    }

    /// 読んでおいた重みのブロックと，活性のブロックの積(blockProducts と同じ)
    @inline(__always)
    static func blockProducts(_ weight: (even: SIMD16<Int16>, odd: SIMD16<Int16>), _ activation: UnsafePointer<Int16>) -> SIMD8<Int32> {
        let (ae, ao) = loadBlock(activation)
        return widenedPairSums(weight.even &* ae &+ weight.odd &* ao)
    }

    /// 偶数番 16 個と奇数番 16 個(符号なしのビットのまま)をブロックとして書く
    @inline(__always)
    static func store(_ even: SIMD16<UInt16>, _ odd: SIMD16<UInt16>, into pointer: UnsafeMutablePointer<Int16>) {
        UnsafeMutableRawPointer(pointer).storeBytes(of: even, as: SIMD16<UInt16>.self)
        UnsafeMutableRawPointer(pointer + 16).storeBytes(of: odd, as: SIMD16<UInt16>.self)
    }

    @inline(__always)
    static func store(_ even: SIMD16<Int16>, _ odd: SIMD16<Int16>, into pointer: UnsafeMutablePointer<Int16>) {
        UnsafeMutableRawPointer(pointer).storeBytes(of: even, as: SIMD16<Int16>.self)
        UnsafeMutableRawPointer(pointer + 16).storeBytes(of: odd, as: SIMD16<Int16>.self)
    }

    /// 要素 0..<16 の偶数番・奇数番(low)と，要素 16..<32 の偶数番・奇数番(high)を 8 個ずつ書く
    @inline(__always)
    static func storeHalves(lowEven: SIMD8<UInt16>, lowOdd: SIMD8<UInt16>, highEven: SIMD8<UInt16>, highOdd: SIMD8<UInt16>,
                            into pointer: UnsafeMutablePointer<Int16>) {
        let raw = UnsafeMutableRawPointer(pointer)
        raw.storeBytes(of: lowEven, as: SIMD8<UInt16>.self)
        raw.storeBytes(of: highEven, toByteOffset: 16, as: SIMD8<UInt16>.self)
        raw.storeBytes(of: lowOdd, toByteOffset: 32, as: SIMD8<UInt16>.self)
        raw.storeBytes(of: highOdd, toByteOffset: 48, as: SIMD8<UInt16>.self)
    }

    /// 16 ビットの 16 レーンを，隣どうし足して 32 ビットの 8 レーンにする
    @inline(__always)
    static func widenedPairSums(_ sums: SIMD16<Int16>) -> SIMD8<Int32> {
        let words = unsafeBitCast(sums, to: SIMD8<Int32>.self)
        return ((words &<< 16) &>> 16) &+ (words &>> 16)
    }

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

    /// 8 レーンの単精度の和
    @inline(__always)
    static func sum(_ value: SIMD8<Float>) -> Float {
        let half = value.lowHalf + value.highHalf
        let quarter = half.lowHalf + half.highHalf
        return quarter[0] + quarter[1]
    }
}
