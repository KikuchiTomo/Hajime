/// 行列とベクトルの積を，整数を単精度で表して FMA(積和)で求める道．
///
/// 重みと活性の量子化した整数を単精度にして掛けて足す．積も和も 2^24 より小さいので単精度で正確に表せ，
/// 整数で求めた和(IntegerLanes の道や ggml の整数の和)とビット単位で同じになる:
/// - 32 個のブロックの型: 積 ≤ 128 × 127，1 レーンに 4 つ足す
/// - q4_K: 重みに 32 個ごとの尺度(6 ビット)を掛けておく(≤ 15 × 63)．1 レーンに 256 個のうち 32 個を足す(≤ 3.9 × 10^6)
/// - q6_K: 重みに 16 個ごとの尺度(8 ビット)を掛けておく(≤ 32 × 128)．1 レーンに 32 個を足す(≤ 1.67 × 10^7 < 2^24)
/// 尺度の掛け方は ggml の x86 の AVX2 の計算に合わせる:
/// - 32 個のブロックの型: ブロックの和にレーンごとに尺度を FMA で掛けて足す(ggml_vec_dot_q8_0_q8_0 の `acc = fmadd(d, (float)和, acc)`．
///   レーンの分け方は違うが，レーンの値は正確な整数なので結果は同じ)
/// - K の型: 256 個の和を整数で正確に求めてから単精度にし，`acc = fmadd(和, d_w × d_a, acc)` で足す．最小値の項も別に同じく足し，
///   最後に引く(並べ替えた重みの積 ggml_gemm_q4_K_8x8_q8_K・q6_K と同じ)
///
/// FMA が 1 命令で使える CPU(arm64，x86 で FMA を有効にして組み立てたとき)はこちらの方が整数の道より速い
///
/// 並べ方: 32 個のブロックを 8 個ずつの 4 本にし，k 本目(k = 0...3)のレーン i に要素 4i + k を置く．
/// 32 バイトを 32 ビットの 8 レーンとして読み，各レーンの k バイト目を取り出すとこの並びになるので，広げるのが速い．
/// 活性も同じ並びにする(内積は同じ要素どうしを掛けるだけなので，並びは結果を変えない)
enum FloatKernels {
    /// ブロックの中の要素 index(0..<32)の並べ替えたあとの位置
    @inline(__always)
    static func laneIndex(_ index: Int) -> Int {
        (index & 3) * 8 + (index >> 2)
    }

    /// 32 ビットの整数(絶対値が 2^22 より小さい)を単精度にする
    @inline(__always)
    static func float(_ value: SIMD8<Int32>) -> SIMD8<Float> {
        IntegerLanes.exactFloat(value)
    }

    /// 32 バイトを 8 レーンとして読み，各レーンの k バイト目を符号付きで取り出す
    @inline(__always)
    static func signedBytes(_ words: SIMD8<Int32>, _ k: Int32) -> SIMD8<Int32> {
        (words &<< SIMD8<Int32>(repeating: 24 - 8 * k)) &>> 24
    }

    /// 各レーンの k バイト目を符号なしで取り出す
    @inline(__always)
    static func unsignedBytes(_ words: SIMD8<UInt32>, _ k: UInt32) -> SIMD8<Int32> {
        unsafeBitCast((words &>> SIMD8<UInt32>(repeating: 8 * k)) & 0xFF, to: SIMD8<Int32>.self)
    }

    @inline(__always)
    static func store(_ value: SIMD8<Float>, _ pointer: UnsafeMutablePointer<Float>) {
        UnsafeMutableRawPointer(pointer).storeBytes(of: value, as: SIMD8<Float>.self)
    }

    /// この組み立てで速い方の道
    static var isPreferred: Bool {
        #if arch(arm64) || HAJIME_FMA
        return true
        #else
        return false
        #endif
    }

    @inline(__always)
    static func load(_ pointer: UnsafePointer<Float>) -> SIMD8<Float> {
        UnsafeRawPointer(pointer).loadUnaligned(as: SIMD8<Float>.self)
    }

    /// c += a × b(FMA が 1 命令で使えるときは FMA．整数の値なので丸めは起きず，どちらでも結果は同じ)
    @inline(__always)
    static func accumulate(_ c: inout SIMD8<Float>, _ a: SIMD8<Float>, _ b: SIMD8<Float>) {
        #if arch(arm64) || HAJIME_FMA
        c.addProduct(a, b)
        #else
        c += a * b
        #endif
    }

    /// total += a × b(1 つの値．FMA が使えるときは丸めは 1 回)
    @inline(__always)
    static func fused(_ total: inout Float, _ a: Float, _ b: Float) {
        #if arch(arm64) || HAJIME_FMA
        total = total.addingProduct(a, b)
        #else
        total += a * b
        #endif
    }

    /// 256 個のブロックの和(レーンの値は正確な整数)を整数で足して単精度にする．
    /// q4_K はレーンが 2^22 より小さいので，大きな数を足して読み替える．q6_K は 2^24 より小さいだけなので 1 つずつ整数にする
    @inline(__always)
    static func blockTotal(_ lanes: SIMD8<Float>, type: TensorType) -> Float {
        if type == .q4_K {
            let integers = unsafeBitCast(lanes + SIMD8<Float>(repeating: 12_582_912), to: SIMD8<Int32>.self) &- 0x4B40_0000
            return Float(IntegerLanes.sum(integers))
        }
        var total: Int32 = 0
        for lane in 0..<8 { total &+= Int32(lanes[lane]) }
        return Float(total)
    }

    /// 尺度を掛けて足す(ggml の fmadd と同じく，FMA が使えるときは丸めは 1 回)
    @inline(__always)
    static func accumulateScaled(_ c: inout SIMD8<Float>, _ a: SIMD8<Float>, _ scale: Float) {
        #if arch(arm64) || HAJIME_FMA
        c.addProduct(a, SIMD8<Float>(repeating: scale))
        #else
        c += a * SIMD8<Float>(repeating: scale)
        #endif
    }
}

extension WeightMatrix {
    /// FloatKernels の道の行列とベクトルの積．重みは 4 行ずつ単精度に広げ(枠 0...3)，トークンを 4 つずつ L1 に置いたまま
    /// 2 行ずつ内積をとる(K の型は 2 行 × 4 トークン，ほかは 2 行 × 2 トークン)
    func multiplyFloat(_ input: ActivationBuffer, base: UnsafeRawPointer, scratch: RowScratch,
                       into output: UnsafeMutablePointer<Float>, outputStride: Int) {
        let tokens = input.rows
        let panel = RowScratch.floatSlots
        var row = 0
        while row < rows {
            let panelRows = min(panel, rows - row)
            for index in 0..<panelRows {
                scratch.expandFloat(type: type, source: base + offset + (row + index) * rowBytes, columns: columns, slot: index)
            }
            var token = 0
            while token < tokens {
                let count = min(4, tokens - token)
                var slot = 0
                while slot < panelRows {
                    if slot + 2 <= panelRows {
                        multiplyPair(scratch, input, slot: slot, row: row + slot, token: token, count: count, into: output, outputStride: outputStride)
                    } else {
                        for t in 0..<count {
                            output[(token + t) * outputStride + row + slot] = dot1x1(scratch, input, slot: slot, token: token + t)
                        }
                    }
                    slot += 2
                }
                token += count
            }
            row += panelRows
        }
    }

    /// 枠 slot と slot + 1 の 2 行と，token から count 個(1...4)のトークン
    @inline(__always)
    private func multiplyPair(_ scratch: RowScratch, _ input: ActivationBuffer, slot: Int, row: Int, token: Int, count: Int,
                              into output: UnsafeMutablePointer<Float>, outputStride: Int) {
        if count == 4 && (type == .q4_K || type == .q6_K) {
            let result = dot2x4(scratch, input, slot: slot, token: token)
            for t in 0..<4 {
                output[(token + t) * outputStride + row] = result[t]
                output[(token + t) * outputStride + row + 1] = result[4 + t]
            }
            return
        }
        var t = 0
        while t + 2 <= count {
            let result = dot2x2(scratch, input, slot: slot, token: token + t)
            output[(token + t) * outputStride + row] = result[0]
            output[(token + t + 1) * outputStride + row] = result[1]
            output[(token + t) * outputStride + row + 1] = result[2]
            output[(token + t + 1) * outputStride + row + 1] = result[3]
            t += 2
        }
        if t < count {
            output[(token + t) * outputStride + row] = dot1x1(scratch, input, slot: slot, token: token + t)
            output[(token + t) * outputStride + row + 1] = dot1x1(scratch, input, slot: slot + 1, token: token + t)
        }
    }

    /// K の型の 2 行(枠 slot と slot + 1)× 4 トークン．返すのは [行 0 のトークン 0...3，行 1 のトークン 0...3]
    @inline(__always)
    private func dot2x4(_ scratch: RowScratch, _ input: ActivationBuffer, slot: Int, token: Int) -> SIMD8<Float> {
        let w0 = scratch.floatLanes + slot * scratch.capacity, w1 = w0 + scratch.capacity
        let a0 = input.floats + token * columns, a1 = a0 + columns, a2 = a1 + columns, a3 = a2 + columns
        let superBlocks = columns / 256
        var totals = KTotals(count: 8)
        for superBlock in 0..<superBlocks {
            var t00 = SIMD8<Float>(), t01 = SIMD8<Float>(), t02 = SIMD8<Float>(), t03 = SIMD8<Float>()
            var t10 = SIMD8<Float>(), t11 = SIMD8<Float>(), t12 = SIMD8<Float>(), t13 = SIMD8<Float>()
            let start = superBlock * 256
            for step in stride(from: start, to: start + 256, by: 8) {
                let x0 = FloatKernels.load(w0 + step), x1 = FloatKernels.load(w1 + step)
                let y0 = FloatKernels.load(a0 + step), y1 = FloatKernels.load(a1 + step)
                let y2 = FloatKernels.load(a2 + step), y3 = FloatKernels.load(a3 + step)
                FloatKernels.accumulate(&t00, x0, y0)
                FloatKernels.accumulate(&t01, x0, y1)
                FloatKernels.accumulate(&t02, x0, y2)
                FloatKernels.accumulate(&t03, x0, y3)
                FloatKernels.accumulate(&t10, x1, y0)
                FloatKernels.accumulate(&t11, x1, y1)
                FloatKernels.accumulate(&t12, x1, y2)
                FloatKernels.accumulate(&t13, x1, y3)
            }
            totals.add(scratch, input, superBlock: superBlock, slot: slot, token: token, lanes: t00, index: 0, type: type, columns: columns)
            totals.add(scratch, input, superBlock: superBlock, slot: slot, token: token + 1, lanes: t01, index: 1, type: type, columns: columns)
            totals.add(scratch, input, superBlock: superBlock, slot: slot, token: token + 2, lanes: t02, index: 2, type: type, columns: columns)
            totals.add(scratch, input, superBlock: superBlock, slot: slot, token: token + 3, lanes: t03, index: 3, type: type, columns: columns)
            totals.add(scratch, input, superBlock: superBlock, slot: slot + 1, token: token, lanes: t10, index: 4, type: type, columns: columns)
            totals.add(scratch, input, superBlock: superBlock, slot: slot + 1, token: token + 1, lanes: t11, index: 5, type: type, columns: columns)
            totals.add(scratch, input, superBlock: superBlock, slot: slot + 1, token: token + 2, lanes: t12, index: 6, type: type, columns: columns)
            totals.add(scratch, input, superBlock: superBlock, slot: slot + 1, token: token + 3, lanes: t13, index: 7, type: type, columns: columns)
        }
        return SIMD8<Float>(totals.result(0), totals.result(1), totals.result(2), totals.result(3),
                            totals.result(4), totals.result(5), totals.result(6), totals.result(7))
    }

    /// 2 行(枠 slot と slot + 1)× 2 トークン．返すのは [行 0 トークン 0，行 0 トークン 1，行 1 トークン 0，行 1 トークン 1]
    @inline(__always)
    private func dot2x2(_ scratch: RowScratch, _ input: ActivationBuffer, slot: Int, token: Int) -> SIMD4<Float> {
        let w0 = scratch.floatLanes + slot * scratch.capacity, w1 = w0 + scratch.capacity
        let a0 = input.floats + token * columns, a1 = a0 + columns
        switch type {
        case .f32, .f16:
            return SIMD4(Self.floatDot(w0, a0, count: columns), Self.floatDot(w0, a1, count: columns),
                         Self.floatDot(w1, a0, count: columns), Self.floatDot(w1, a1, count: columns))
        case .q4_0, .q5_0, .q8_0, .iq4_nl, .q5_1:
            let blocks = columns / 32
            let d0 = scratch.blockScales + slot * scratch.blockCapacity, d1 = d0 + scratch.blockCapacity
            let s0 = input.scales + token * blocks, s1 = s0 + blocks
            var c00 = SIMD8<Float>(), c01 = SIMD8<Float>(), c10 = SIMD8<Float>(), c11 = SIMD8<Float>()
            for block in 0..<blocks {
                var t00 = SIMD8<Float>(), t01 = SIMD8<Float>(), t10 = SIMD8<Float>(), t11 = SIMD8<Float>()
                let start = block * 32
                for step in stride(from: start, to: start + 32, by: 8) {
                    let x0 = FloatKernels.load(w0 + step), x1 = FloatKernels.load(w1 + step)
                    let y0 = FloatKernels.load(a0 + step), y1 = FloatKernels.load(a1 + step)
                    FloatKernels.accumulate(&t00, x0, y0)
                    FloatKernels.accumulate(&t01, x0, y1)
                    FloatKernels.accumulate(&t10, x1, y0)
                    FloatKernels.accumulate(&t11, x1, y1)
                }
                FloatKernels.accumulateScaled(&c00, t00, d0[block] * s0[block])
                FloatKernels.accumulateScaled(&c01, t01, d0[block] * s1[block])
                FloatKernels.accumulateScaled(&c10, t10, d1[block] * s0[block])
                FloatKernels.accumulateScaled(&c11, t11, d1[block] * s1[block])
            }
            var result = SIMD4(IntegerLanes.sum(c00), IntegerLanes.sum(c01), IntegerLanes.sum(c10), IntegerLanes.sum(c11))
            if type == .q5_1 {
                let m0 = scratch.blockMinimums + slot * scratch.blockCapacity, m1 = m0 + scratch.blockCapacity
                let o0 = input.offsets + token * blocks, o1 = o0 + blocks
                for block in 0..<blocks {
                    result += SIMD4(m0[block] * o0[block], m0[block] * o1[block], m1[block] * o0[block], m1[block] * o1[block])
                }
            }
            return result
        case .q4_K, .q6_K:
            var totals = KTotals(count: 4)
            for superBlock in 0..<(columns / 256) {
                var t00 = SIMD8<Float>(), t01 = SIMD8<Float>(), t10 = SIMD8<Float>(), t11 = SIMD8<Float>()
                let start = superBlock * 256
                for step in stride(from: start, to: start + 256, by: 8) {
                    let x0 = FloatKernels.load(w0 + step), x1 = FloatKernels.load(w1 + step)
                    let y0 = FloatKernels.load(a0 + step), y1 = FloatKernels.load(a1 + step)
                    FloatKernels.accumulate(&t00, x0, y0)
                    FloatKernels.accumulate(&t01, x0, y1)
                    FloatKernels.accumulate(&t10, x1, y0)
                    FloatKernels.accumulate(&t11, x1, y1)
                }
                totals.add(scratch, input, superBlock: superBlock, slot: slot, token: token, lanes: t00, index: 0, type: type, columns: columns)
                totals.add(scratch, input, superBlock: superBlock, slot: slot, token: token + 1, lanes: t01, index: 1, type: type, columns: columns)
                totals.add(scratch, input, superBlock: superBlock, slot: slot + 1, token: token, lanes: t10, index: 2, type: type, columns: columns)
                totals.add(scratch, input, superBlock: superBlock, slot: slot + 1, token: token + 1, lanes: t11, index: 3, type: type, columns: columns)
            }
            return SIMD4(totals.result(0), totals.result(1), totals.result(2), totals.result(3))
        }
    }

    /// 1 行(枠 slot)× 1 トークン
    private func dot1x1(_ scratch: RowScratch, _ input: ActivationBuffer, slot: Int, token: Int) -> Float {
        let w = scratch.floatLanes + slot * scratch.capacity
        let a = input.floats + token * columns
        switch type {
        case .f32, .f16:
            return Self.floatDot(w, a, count: columns)
        case .q4_0, .q5_0, .q8_0, .iq4_nl, .q5_1:
            let blocks = columns / 32
            let d = scratch.blockScales + slot * scratch.blockCapacity
            let s = input.scales + token * blocks
            var c = SIMD8<Float>()
            for block in 0..<blocks {
                var t = SIMD8<Float>()
                for step in stride(from: block * 32, to: block * 32 + 32, by: 8) {
                    FloatKernels.accumulate(&t, FloatKernels.load(w + step), FloatKernels.load(a + step))
                }
                FloatKernels.accumulateScaled(&c, t, d[block] * s[block])
            }
            var result = IntegerLanes.sum(c)
            if type == .q5_1 {
                let m = scratch.blockMinimums + slot * scratch.blockCapacity
                let o = input.offsets + token * blocks
                for block in 0..<blocks { result += m[block] * o[block] }
            }
            return result
        case .q4_K, .q6_K:
            var totals = KTotals(count: 1)
            for superBlock in 0..<(columns / 256) {
                var t = SIMD8<Float>()
                for step in stride(from: superBlock * 256, to: superBlock * 256 + 256, by: 8) {
                    FloatKernels.accumulate(&t, FloatKernels.load(w + step), FloatKernels.load(a + step))
                }
                totals.add(scratch, input, superBlock: superBlock, slot: slot, token: token, lanes: t, index: 0, type: type, columns: columns)
            }
            return totals.result(0)
        }
    }
}

/// K の型の内積の足し先(ggml_gemm_q4_K_8x8_q8_K と同じく，尺度の項と最小値の項を別に足して最後に引く)
private struct KTotals {
    var sums: SIMD8<Float> = SIMD8<Float>()
    var minimums: SIMD8<Float> = SIMD8<Float>()

    init(count: Int) {
        precondition(count <= 8, "足し先は 8 つまで")
    }

    @inline(__always)
    mutating func add(_ scratch: RowScratch, _ input: ActivationBuffer, superBlock: Int, slot: Int, token: Int, lanes: SIMD8<Float>,
                      index: Int, type: TensorType, columns: Int) {
        let superBlocks = columns / 256
        let activationScale = input.scales[token * superBlocks + superBlock]
        var sum = sums[index]
        FloatKernels.fused(&sum, FloatKernels.blockTotal(lanes, type: type), scratch.superScales[slot * scratch.superCapacity + superBlock] * activationScale)
        sums[index] = sum
        if type == .q4_K {
            // 8 つの 32 個のブロックの最小値 × 活性の和(整数)．8 レーンで掛けて足す
            let blocks = columns / 32
            let m = UnsafeRawPointer(scratch.subMinimums + slot * scratch.blockCapacity + superBlock * 8).loadUnaligned(as: SIMD8<Int32>.self)
            let b = UnsafeRawPointer(input.blockSums + token * blocks + superBlock * 8).loadUnaligned(as: SIMD8<Int32>.self)
            let integer = IntegerLanes.sum(m &* b)
            var minimum = minimums[index]
            FloatKernels.fused(&minimum, Float(integer), scratch.superMinimums[slot * scratch.superCapacity + superBlock] * activationScale)
            minimums[index] = minimum
        }
    }

    func result(_ index: Int) -> Float { sums[index] - minimums[index] }
}

extension RowScratch {
    /// 行を単精度の整数の値(FloatKernels の並べ方)に広げて枠 slot に置く．K の型は重みに小さな尺度を掛けておく
    func expandFloat(type: TensorType, source: UnsafeRawPointer, columns: Int, slot: Int) {
        precondition(columns <= capacity && slot < Self.floatSlots, "行が確保した長さを超える")
        let output = floatLanes + slot * capacity
        switch type {
        case .f32, .f16:
            // 単精度・半精度の重みは並べ替えない(活性もそのまま)
            Dequantization.row(type: type, source: source, count: columns, into: output)
        case .q8_0, .q4_0, .q5_0, .q5_1, .iq4_nl:
            let blocks = columns / 32
            let bytes = type.blockBytes
            let scales = blockScales + slot * blockCapacity
            let minimums = blockMinimums + slot * blockCapacity
            for block in 0..<blocks {
                let pointer = source + block * bytes
                let target = output + block * 32
                scales[block] = HalfPrecision.float(pointer.loadUnaligned(as: UInt16.self))
                switch type {
                case .q8_0:
                    let words = (pointer + 2).loadUnaligned(as: SIMD8<Int32>.self)
                    for k in 0..<4 { FloatKernels.store(FloatKernels.float(FloatKernels.signedBytes(words, Int32(k))), target + k * 8) }
                case .q4_0:
                    // 要素 i(0..<16)は i バイト目の下位 4 ビット，要素 i + 16 は上位 4 ビット．16 バイトを 2 回読んで 8 レーンにする
                    let words = Self.nibbleWords(pointer + 2)
                    let bias = SIMD8<Int32>(repeating: 8)
                    for k in 0..<4 {
                        let values = Self.nibbles(words, UInt32(k)) &- bias
                        FloatKernels.store(FloatKernels.float(values), target + k * 8)
                    }
                case .q5_0, .q5_1:
                    let header = type == .q5_1 ? 4 : 2
                    if type == .q5_1 { minimums[block] = HalfPrecision.float((pointer + 2).loadUnaligned(as: UInt16.self)) }
                    let high = SIMD8<UInt32>(repeating: (pointer + header).loadUnaligned(as: UInt32.self).littleEndian)
                    let words = Self.nibbleWords(pointer + header + 4)
                    let bias = SIMD8<Int32>(repeating: type == .q5_1 ? 0 : 16)
                    for k in 0..<4 {
                        // 要素 4i + k の 5 ビット目は high のビット 4i + k
                        let shifts = SIMD8<UInt32>(0, 4, 8, 12, 16, 20, 24, 28) &+ UInt32(k)
                        let fifth = unsafeBitCast(((high &>> shifts) & 1) &<< 4, to: SIMD8<Int32>.self)
                        let values = (Self.nibbles(words, UInt32(k)) | fifth) &- bias
                        FloatKernels.store(FloatKernels.float(values), target + k * 8)
                    }
                case .iq4_nl:
                    // 表は単精度で持ち，配列の範囲の確かめを通さずに引く(4 ビットの値なので範囲の中)
                    let values = (pointer + 2).assumingMemoryBound(to: UInt8.self)
                    let table = iq4FloatValues
                    for index in 0..<16 {
                        target[FloatKernels.laneIndex(index)] = table[Int(values[index] & 0x0F)]
                        target[FloatKernels.laneIndex(index + 16)] = table[Int(values[index] >> 4)]
                    }
                default:
                    break
                }
            }
        case .q4_K:
            for superBlock in 0..<(columns / 256) {
                let pointer = source + superBlock * 144
                superScales[slot * superCapacity + superBlock] = HalfPrecision.float(pointer.loadUnaligned(as: UInt16.self))
                superMinimums[slot * superCapacity + superBlock] = HalfPrecision.float((pointer + 2).loadUnaligned(as: UInt16.self))
                let packed = (pointer + 4).assumingMemoryBound(to: UInt8.self)
                for chunk in 0..<4 {
                    let (lowScale, lowMinimum) = Dequantization.q4_KScaleAndMinimum(chunk * 2, packed)
                    let (highScale, highMinimum) = Dequantization.q4_KScaleAndMinimum(chunk * 2 + 1, packed)
                    subMinimums[slot * blockCapacity + superBlock * 8 + chunk * 2] = Int32(lowMinimum)
                    subMinimums[slot * blockCapacity + superBlock * 8 + chunk * 2 + 1] = Int32(highMinimum)
                    // 64 個の前の 32 個は 32 バイトの下位 4 ビット，後ろの 32 個は上位 4 ビット．尺度を掛けた整数にする
                    // 尺度は単精度で掛ける(小さな整数どうしなので正確．整数の掛け算より速い)
                    let words = (pointer + 16 + chunk * 32).loadUnaligned(as: SIMD8<UInt32>.self)
                    let low = SIMD8<Float>(repeating: Float(lowScale)), high = SIMD8<Float>(repeating: Float(highScale))
                    let target = output + superBlock * 256 + chunk * 64
                    for k in 0..<4 {
                        let byte = FloatKernels.unsignedBytes(words, UInt32(k))
                        FloatKernels.store(FloatKernels.float(byte & 0x0F) * low, target + k * 8)
                        FloatKernels.store(FloatKernels.float(byte &>> 4) * high, target + 32 + k * 8)
                    }
                }
            }
        case .q6_K:
            for superBlock in 0..<(columns / 256) {
                let pointer = source + superBlock * 210
                superScales[slot * superCapacity + superBlock] = HalfPrecision.float((pointer + 208).loadUnaligned(as: UInt16.self))
                for half in 0..<2 {
                    let first = (pointer + half * 64).loadUnaligned(as: SIMD8<UInt32>.self)
                    let second = (pointer + half * 64 + 32).loadUnaligned(as: SIMD8<UInt32>.self)
                    let high = (pointer + 128 + half * 32).loadUnaligned(as: SIMD8<UInt32>.self)
                    let scales = pointer + 192 + half * 8
                    let target = output + superBlock * 256 + half * 128
                    for part in 0..<4 {
                        // 32 個の前の 16 個(レーン 0...3)と後ろの 16 個(レーン 4...7)で尺度が違う
                        let a = Int32(scales.load(fromByteOffset: part * 2, as: Int8.self))
                        let b = Int32(scales.load(fromByteOffset: part * 2 + 1, as: Int8.self))
                        let scale = SIMD8<Float>(Float(a), Float(a), Float(a), Float(a), Float(b), Float(b), Float(b), Float(b))
                        let source = part % 2 == 0 ? first : second
                        let nibbleShift: Int32 = part < 2 ? 0 : 4
                        for k in 0..<4 {
                            let low = (FloatKernels.unsignedBytes(source, UInt32(k)) &>> SIMD8<Int32>(repeating: nibbleShift)) & 0x0F
                            let top = (FloatKernels.unsignedBytes(high, UInt32(k)) &>> SIMD8<Int32>(repeating: Int32(part * 2))) & 3
                            let value = (low | (top &<< 4)) &- 32
                            FloatKernels.store(FloatKernels.float(value) * scale, target + part * 32 + k * 8)
                        }
                    }
                }
            }
        }
    }

    /// 4 ビットの値を 16 バイトに詰めたブロック(要素 i は i バイト目の下位，要素 i + 16 は上位)を，8 レーンの 32 ビットにして読む．
    /// レーン 0...3 は 16 バイトの 4 語，レーン 4...7 は同じ 4 語(上位 4 ビットを取る)
    @inline(__always)
    static func nibbleWords(_ pointer: UnsafeRawPointer) -> SIMD8<UInt32> {
        let words = pointer.loadUnaligned(as: SIMD4<UInt32>.self)
        return SIMD8<UInt32>(lowHalf: words, highHalf: words)
    }

    /// nibbleWords のレーン i の k バイト目の，レーン 0...3 は下位 4 ビット(要素 4i + k)，レーン 4...7 は上位 4 ビット(要素 16 + 4(i - 4) + k)
    @inline(__always)
    static func nibbles(_ words: SIMD8<UInt32>, _ k: UInt32) -> SIMD8<Int32> {
        let shifts = SIMD8<UInt32>(0, 0, 0, 0, 4, 4, 4, 4) &+ 8 * k
        return unsafeBitCast((words &>> shifts) & 0x0F, to: SIMD8<Int32>.self)
    }
}
