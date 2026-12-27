/// 重みの行列(GGUF の 2 次元のテンソル)．形は [列(内側)，行]．ファイルの中身を量子化のまま使う
struct WeightMatrix: Sendable {
    let name: String
    let type: TensorType
    /// 列の数(入力の長さ)
    let columns: Int
    /// 行の数(出力の長さ)
    let rows: Int
    /// ファイルの先頭からの位置
    let offset: Int
    let rowBytes: Int

    init(_ info: GGUFTensorInfo) throws(InferenceError) {
        guard info.shape.count == 2 || (info.shape.count > 2 && info.shape.dropFirst(2).allSatisfy { $0 == 1 }),
              let rowBytes = info.type.rowBytes(elements: info.shape[0]) else {
            throw .missingTensor(info.name)
        }
        name = info.name
        type = info.type
        columns = info.shape[0]
        rows = info.shape[1]
        offset = info.offset
        self.rowBytes = rowBytes
    }

    /// 行 row を単精度に戻す(ggml の dequantize_row と同じ計算)
    func dequantizeRow(_ row: Int, base: UnsafeRawPointer, into output: UnsafeMutablePointer<Float>) {
        Dequantization.row(type: type, source: base + offset + row * rowBytes, count: columns, into: output)
    }

    /// output[n × outputStride + 行] = この行列の行 · input の行 n．
    /// 行ごとに重みを整数の並び(IntegerLanes)に広げ，入力のすべての行との内積をとる
    /// - Parameter usesFloatKernels: FloatKernels の道を使うか(既定はこの組み立てで速い方．試験では両方を確かめる)
    func multiply(_ input: ActivationBuffer, base: UnsafeRawPointer, scratch: RowScratch,
                  into output: UnsafeMutablePointer<Float>, outputStride: Int, usesFloatKernels: Bool = FloatKernels.isPreferred) {
        precondition(input.columns == columns && input.type == type.activationType, "活性の形が重みと合わない")
        if usesFloatKernels {
            multiplyFloat(input, base: base, scratch: scratch, into: output, outputStride: outputStride)
            return
        }
        let tokens = input.rows
        for row in 0..<rows {
            let source = base + offset + row * rowBytes
            switch type {
            case .f32, .f16:
                let weights = scratch.values
                Dequantization.row(type: type, source: source, count: columns, into: weights)
                for token in 0..<tokens {
                    output[token * outputStride + row] = Self.floatDot(weights, input.values + token * columns, count: columns)
                }
            case .q4_0, .q5_0, .q8_0, .iq4_nl, .q5_1:
                scratch.expandBlocks(type: type, source: source, columns: columns)
                var token = 0
                while token + 4 <= tokens {
                    let results = blockDot4(scratch, input, token: token)
                    for index in 0..<4 { output[(token + index) * outputStride + row] = results[index] }
                    token += 4
                }
                while token < tokens {
                    output[token * outputStride + row] = blockDot(scratch, input, token: token)
                    token += 1
                }
            case .q4_K:
                scratch.expandQ4_K(source: source, columns: columns)
                var token = 0
                while token + 4 <= tokens {
                    let results = q4_KDot4(scratch, input, token: token)
                    for index in 0..<4 { output[(token + index) * outputStride + row] = results[index] }
                    token += 4
                }
                while token < tokens {
                    output[token * outputStride + row] = q4_KDot(scratch, input, token: token)
                    token += 1
                }
            case .q6_K:
                scratch.expandQ6_K(source: source, columns: columns)
                var token = 0
                while token + 4 <= tokens {
                    let results = q6_KDot4(scratch, input, token: token)
                    for index in 0..<4 { output[(token + index) * outputStride + row] = results[index] }
                    token += 4
                }
                while token < tokens {
                    output[token * outputStride + row] = q6_KDot(scratch, input, token: token)
                    token += 1
                }
            }
        }
    }

    // MARK: - 内積

    @inline(__always)
    static func floatDot(_ a: UnsafePointer<Float>, _ b: UnsafePointer<Float>, count: Int) -> Float {
        var accumulator = SIMD8<Float>()
        var index = 0
        while index + 8 <= count {
            let x = UnsafeRawPointer(a + index).loadUnaligned(as: SIMD8<Float>.self)
            let y = UnsafeRawPointer(b + index).loadUnaligned(as: SIMD8<Float>.self)
            accumulator += x * y
            index += 8
        }
        var total = IntegerLanes.sum(accumulator)
        while index < count {
            total += a[index] * b[index]
            index += 1
        }
        return total
    }

    /// 32 個のブロックの型(q4_0・q5_0・q5_1・q8_0・iq4_nl)と q8_0・q8_1 の内積
    @inline(__always)
    private func blockDot(_ scratch: RowScratch, _ input: ActivationBuffer, token: Int) -> Float {
        let blocks = columns / 32
        let activation = input.lanes + token * columns
        let activationScales = input.scales + token * blocks
        var accumulator = SIMD8<Float>()
        for block in 0..<blocks {
            let products = IntegerLanes.blockProducts(scratch.lanes + block * 32, activation + block * 32)
            let scale = scratch.blockScales[block] * activationScales[block]
            accumulator += IntegerLanes.exactFloat(products) * SIMD8<Float>(repeating: scale)
        }
        var total = IntegerLanes.sum(accumulator)
        if type == .q5_1 {
            let offsets = input.offsets + token * blocks
            for block in 0..<blocks { total += scratch.blockMinimums[block] * offsets[block] }
        }
        return total
    }

    // 4 つのトークンをまとめる版．重みのブロックを 1 度読んで 4 つの活性と掛ける(計算の順は 1 つずつの版と同じ)

    @inline(__always)
    private func blockDot4(_ scratch: RowScratch, _ input: ActivationBuffer, token: Int) -> SIMD4<Float> {
        let blocks = columns / 32
        let a0 = input.lanes + token * columns, a1 = a0 + columns, a2 = a1 + columns, a3 = a2 + columns
        let s0 = input.scales + token * blocks, s1 = s0 + blocks, s2 = s1 + blocks, s3 = s2 + blocks
        var c0 = SIMD8<Float>(), c1 = SIMD8<Float>(), c2 = SIMD8<Float>(), c3 = SIMD8<Float>()
        for block in 0..<blocks {
            let weights = IntegerLanes.loadBlock(scratch.lanes + block * 32)
            let scale = scratch.blockScales[block]
            let offset = block * 32
            c0 += IntegerLanes.exactFloat(IntegerLanes.blockProducts(weights, a0 + offset)) * SIMD8<Float>(repeating: scale * s0[block])
            c1 += IntegerLanes.exactFloat(IntegerLanes.blockProducts(weights, a1 + offset)) * SIMD8<Float>(repeating: scale * s1[block])
            c2 += IntegerLanes.exactFloat(IntegerLanes.blockProducts(weights, a2 + offset)) * SIMD8<Float>(repeating: scale * s2[block])
            c3 += IntegerLanes.exactFloat(IntegerLanes.blockProducts(weights, a3 + offset)) * SIMD8<Float>(repeating: scale * s3[block])
        }
        var totals = SIMD4<Float>(IntegerLanes.sum(c0), IntegerLanes.sum(c1), IntegerLanes.sum(c2), IntegerLanes.sum(c3))
        if type == .q5_1 {
            for index in 0..<4 {
                let offsets = input.offsets + (token + index) * blocks
                for block in 0..<blocks { totals[index] += scratch.blockMinimums[block] * offsets[block] }
            }
        }
        return totals
    }

    @inline(__always)
    private func q4_KDot4(_ scratch: RowScratch, _ input: ActivationBuffer, token: Int) -> SIMD4<Float> {
        let superBlocks = columns / 256
        let blocks = columns / 32
        let a0 = input.lanes + token * columns, a1 = a0 + columns, a2 = a1 + columns, a3 = a2 + columns
        var totals = SIMD4<Float>()
        for superBlock in 0..<superBlocks {
            var c0 = SIMD8<Int32>(), c1 = SIMD8<Int32>(), c2 = SIMD8<Int32>(), c3 = SIMD8<Int32>()
            var minimums = SIMD4<Int32>()
            for sub in 0..<8 {
                let block = superBlock * 8 + sub
                let weights = IntegerLanes.loadBlock(scratch.lanes + block * 32)
                let scale = SIMD8<Int32>(repeating: scratch.subScales[block])
                let offset = block * 32
                c0 &+= IntegerLanes.blockProducts(weights, a0 + offset) &* scale
                c1 &+= IntegerLanes.blockProducts(weights, a1 + offset) &* scale
                c2 &+= IntegerLanes.blockProducts(weights, a2 + offset) &* scale
                c3 &+= IntegerLanes.blockProducts(weights, a3 + offset) &* scale
                let sums = input.blockSums + token * blocks + block
                minimums &+= SIMD4<Int32>(sums[0], sums[blocks], sums[blocks * 2], sums[blocks * 3]) &* scratch.subMinimums[block]
            }
            let integers = SIMD4<Int32>(IntegerLanes.sum(c0), IntegerLanes.sum(c1), IntegerLanes.sum(c2), IntegerLanes.sum(c3))
            for index in 0..<4 {
                let activationScale = input.scales[(token + index) * superBlocks + superBlock]
                totals[index] += scratch.superScales[superBlock] * activationScale * Float(integers[index])
                    - scratch.superMinimums[superBlock] * activationScale * Float(minimums[index])
            }
        }
        return totals
    }

    @inline(__always)
    private func q6_KDot4(_ scratch: RowScratch, _ input: ActivationBuffer, token: Int) -> SIMD4<Float> {
        let superBlocks = columns / 256
        let a0 = input.lanes + token * columns, a1 = a0 + columns, a2 = a1 + columns, a3 = a2 + columns
        var totals = SIMD4<Float>()
        for superBlock in 0..<superBlocks {
            var c0 = SIMD8<Int32>(), c1 = SIMD8<Int32>(), c2 = SIMD8<Int32>(), c3 = SIMD8<Int32>()
            for sub in 0..<8 {
                let block = superBlock * 8 + sub
                let weights = IntegerLanes.loadBlock(scratch.lanes + block * 32)
                let scale = scratch.laneScales[block]
                let offset = block * 32
                c0 &+= IntegerLanes.blockProducts(weights, a0 + offset) &* scale
                c1 &+= IntegerLanes.blockProducts(weights, a1 + offset) &* scale
                c2 &+= IntegerLanes.blockProducts(weights, a2 + offset) &* scale
                c3 &+= IntegerLanes.blockProducts(weights, a3 + offset) &* scale
            }
            let integers = SIMD4<Int32>(IntegerLanes.sum(c0), IntegerLanes.sum(c1), IntegerLanes.sum(c2), IntegerLanes.sum(c3))
            for index in 0..<4 {
                totals[index] += scratch.superScales[superBlock] * input.scales[(token + index) * superBlocks + superBlock] * Float(integers[index])
            }
        }
        return totals
    }

    /// q4_K と q8_K の内積(ggml の ggml_vec_dot_q4_K_q8_K と同じ整数の和)
    @inline(__always)
    private func q4_KDot(_ scratch: RowScratch, _ input: ActivationBuffer, token: Int) -> Float {
        let superBlocks = columns / 256
        let activation = input.lanes + token * columns
        let sums = input.blockSums + token * (columns / 32)
        var total: Float = 0
        for superBlock in 0..<superBlocks {
            var accumulator = SIMD8<Int32>()
            var minimums: Int32 = 0
            for sub in 0..<8 {
                let block = superBlock * 8 + sub
                let products = IntegerLanes.blockProducts(scratch.lanes + block * 32, activation + block * 32)
                accumulator &+= products &* SIMD8<Int32>(repeating: scratch.subScales[block])
                minimums &+= scratch.subMinimums[block] &* sums[block]
            }
            let activationScale = input.scales[token * superBlocks + superBlock]
            let scale = scratch.superScales[superBlock] * activationScale
            let minimum = scratch.superMinimums[superBlock] * activationScale
            total += scale * Float(IntegerLanes.sum(accumulator)) - minimum * Float(minimums)
        }
        return total
    }

    /// q6_K と q8_K の内積(ggml の ggml_vec_dot_q6_K_q8_K と同じ整数の和)
    @inline(__always)
    private func q6_KDot(_ scratch: RowScratch, _ input: ActivationBuffer, token: Int) -> Float {
        let superBlocks = columns / 256
        let activation = input.lanes + token * columns
        var total: Float = 0
        for superBlock in 0..<superBlocks {
            var accumulator = SIMD8<Int32>()
            for sub in 0..<8 {
                let block = superBlock * 8 + sub
                let products = IntegerLanes.blockProducts(scratch.lanes + block * 32, activation + block * 32)
                accumulator &+= products &* scratch.laneScales[block]
            }
            let scale = scratch.superScales[superBlock] * input.scales[token * superBlocks + superBlock]
            total += scale * Float(IntegerLanes.sum(accumulator))
        }
        return total
    }
}

/// 重みの 1 行を広げておく場所(推論の文脈ごとに 1 つ持つ)
final class RowScratch {
    let capacity: Int
    /// 整数(IntegerLanes の並べ方)
    let lanes: UnsafeMutablePointer<Int16>
    /// 32 個のブロックの型の尺度 d と q5_1 の m
    let blockScales: UnsafeMutablePointer<Float>
    let blockMinimums: UnsafeMutablePointer<Float>
    /// K の型の 256 個ごとの d と dmin
    let superScales: UnsafeMutablePointer<Float>
    let superMinimums: UnsafeMutablePointer<Float>
    /// q4_K の 32 個ごとの尺度と最小値(6 ビット)
    let subScales: UnsafeMutablePointer<Int32>
    let subMinimums: UnsafeMutablePointer<Int32>
    /// q6_K の 32 個ごとの尺度(前の 16 個の尺度 × 4 レーン，後ろの 16 個の尺度 × 4 レーン)
    let laneScales: UnsafeMutablePointer<SIMD8<Int32>>
    /// f32・f16 の行
    let values: UnsafeMutablePointer<Float>
    /// iq4_nl の 16 の値の単精度の表
    let iq4FloatValues: UnsafeMutablePointer<Float>
    /// FloatKernels の道で広げておく行の数(枠)
    static let floatSlots = 4
    /// FloatKernels の道の行(枠 0...3．枠ごとに capacity 個)
    let floatLanes: UnsafeMutablePointer<Float>
    /// 枠ごとの 32 個のブロックの数と 256 個のブロックの数(尺度の並びの間隔)
    let blockCapacity: Int
    let superCapacity: Int

    init(columns: Int) {
        capacity = columns
        let blocks = columns / 32 + 1
        blockCapacity = blocks
        superCapacity = columns / 256 + 1
        lanes = .allocate(capacity: columns + 32)
        let slots = Self.floatSlots
        blockScales = .allocate(capacity: blocks * slots)
        blockMinimums = .allocate(capacity: blocks * slots)
        superScales = .allocate(capacity: superCapacity * slots)
        superMinimums = .allocate(capacity: superCapacity * slots)
        subScales = .allocate(capacity: blocks)
        subMinimums = .allocate(capacity: blocks * slots)
        laneScales = .allocate(capacity: blocks)
        values = .allocate(capacity: columns)
        floatLanes = .allocate(capacity: columns * slots)
        iq4FloatValues = .allocate(capacity: 16)
        for (index, value) in Self.iq4Values.enumerated() { iq4FloatValues[index] = Float(value) }
    }

    deinit {
        floatLanes.deallocate()
        iq4FloatValues.deallocate()
        lanes.deallocate()
        blockScales.deallocate()
        blockMinimums.deallocate()
        superScales.deallocate()
        superMinimums.deallocate()
        subScales.deallocate()
        subMinimums.deallocate()
        laneScales.deallocate()
        values.deallocate()
    }

    /// iq4_nl の 16 の値(ggml の kvalues_iq4nl)
    static let iq4Values: [Int16] = [-127, -104, -83, -65, -49, -35, -22, -10, 1, 13, 25, 38, 53, 69, 89, 113]

    /// 32 個のブロックの型の行を広げる
    func expandBlocks(type: TensorType, source: UnsafeRawPointer, columns: Int) {
        precondition(columns <= capacity, "行が確保した長さを超える")
        let blocks = columns / 32
        let blockBytes = type.blockBytes
        for block in 0..<blocks {
            let pointer = source + block * blockBytes
            let output = lanes + block * 32
            blockScales[block] = HalfPrecision.float(pointer.loadUnaligned(as: UInt16.self))
            switch type {
            case .q8_0:
                // 2 バイトずつ読み，下のバイト(偶数番)と上のバイト(奇数番)を符号付きで 16 ビットに広げる
                let words = (pointer + 2).loadUnaligned(as: SIMD16<Int16>.self)
                IntegerLanes.store((words &<< 8) &>> 8, words &>> 8, into: output)
            case .q4_0:
                // 要素 i(0..<16)は i バイト目の下位 4 ビット，要素 i + 16 は上位 4 ビット
                let bytes = (pointer + 2).loadUnaligned(as: SIMD8<UInt16>.self)
                let bias = SIMD8<UInt16>(repeating: 8)
                IntegerLanes.storeHalves(lowEven: (bytes & 0x000F) &- bias, lowOdd: ((bytes &>> 8) & 0x000F) &- bias,
                                         highEven: ((bytes &>> 4) & 0x000F) &- bias, highOdd: (bytes &>> 12) &- bias, into: output)
            case .iq4_nl:
                let values = (pointer + 2).assumingMemoryBound(to: UInt8.self)
                Self.iq4Values.withUnsafeBufferPointer { table in
                    for index in 0..<16 {
                        output[IntegerLanes.laneIndex(index)] = table[Int(values[index] & 0x0F)]
                        output[IntegerLanes.laneIndex(index + 16)] = table[Int(values[index] >> 4)]
                    }
                }
            case .q5_0:
                let high = (pointer + 2).loadUnaligned(as: UInt32.self).littleEndian
                let values = (pointer + 6).assumingMemoryBound(to: UInt8.self)
                for index in 0..<16 {
                    let low = Int16(values[index] & 0x0F) | Int16((high >> UInt32(index)) & 1) << 4
                    let upper = Int16(values[index] >> 4) | Int16((high >> UInt32(index + 16)) & 1) << 4
                    output[IntegerLanes.laneIndex(index)] = low - 16
                    output[IntegerLanes.laneIndex(index + 16)] = upper - 16
                }
            case .q5_1:
                blockMinimums[block] = HalfPrecision.float((pointer + 2).loadUnaligned(as: UInt16.self))
                let high = (pointer + 4).loadUnaligned(as: UInt32.self).littleEndian
                let values = (pointer + 8).assumingMemoryBound(to: UInt8.self)
                for index in 0..<16 {
                    output[IntegerLanes.laneIndex(index)] = Int16(values[index] & 0x0F) | Int16((high >> UInt32(index)) & 1) << 4
                    output[IntegerLanes.laneIndex(index + 16)] = Int16(values[index] >> 4) | Int16((high >> UInt32(index + 16)) & 1) << 4
                }
            case .f32, .f16, .q4_K, .q6_K:
                preconditionFailure("32 個のブロックの型ではない")
            }
        }
    }

    /// q4_K の行を広げる．256 個は 64 個ずつ 4 つに分かれ，各 64 個の前の 32 個が下位 4 ビット，後ろの 32 個が上位 4 ビット
    func expandQ4_K(source: UnsafeRawPointer, columns: Int) {
        precondition(columns <= capacity, "行が確保した長さを超える")
        for superBlock in 0..<(columns / 256) {
            let pointer = source + superBlock * 144
            superScales[superBlock] = HalfPrecision.float(pointer.loadUnaligned(as: UInt16.self))
            superMinimums[superBlock] = HalfPrecision.float((pointer + 2).loadUnaligned(as: UInt16.self))
            let scales = (pointer + 4).assumingMemoryBound(to: UInt8.self)
            for sub in 0..<8 {
                let (scale, minimum) = Dequantization.q4_KScaleAndMinimum(sub, scales)
                subScales[superBlock * 8 + sub] = Int32(scale)
                subMinimums[superBlock * 8 + sub] = Int32(minimum)
            }
            for chunk in 0..<4 {
                let low = lanes + superBlock * 256 + chunk * 64
                // 32 バイトを 2 バイトずつ読む．偶数番のバイトは下の 8 ビット，奇数番は上の 8 ビット
                let words = (pointer + 16 + chunk * 32).loadUnaligned(as: SIMD16<UInt16>.self)
                IntegerLanes.store(words & 0x000F, (words &>> 8) & 0x000F, into: low)
                IntegerLanes.store((words &>> 4) & 0x000F, words &>> 12, into: low + 32)
            }
        }
    }

    /// q6_K の行を広げる．値は 6 ビット - 32，尺度は 16 個ごとの 8 ビットの整数
    func expandQ6_K(source: UnsafeRawPointer, columns: Int) {
        precondition(columns <= capacity, "行が確保した長さを超える")
        for superBlock in 0..<(columns / 256) {
            let pointer = source + superBlock * 210
            let lowBits = pointer.assumingMemoryBound(to: UInt8.self)
            let highBits = (pointer + 128).assumingMemoryBound(to: UInt8.self)
            let scales = pointer + 192
            superScales[superBlock] = HalfPrecision.float((pointer + 208).loadUnaligned(as: UInt16.self))
            for sub in 0..<8 {
                let first = Int32(scales.load(fromByteOffset: sub * 2, as: Int8.self))
                let second = Int32(scales.load(fromByteOffset: sub * 2 + 1, as: Int8.self))
                laneScales[superBlock * 8 + sub] = SIMD8<Int32>(first, first, first, first, second, second, second, second)
            }
            let output = lanes + superBlock * 256
            let bias = SIMD16<UInt16>(repeating: 32)
            for half in 0..<2 {
                // 128 個は 32 個ずつ 4 つに分かれる．要素 i の下位 4 ビットは ql[i] か ql[i + 32] の上下，上位 2 ビットは qh[i] の 2 ビットずつ
                let first = UnsafeRawPointer(lowBits + half * 64).loadUnaligned(as: SIMD16<UInt16>.self)
                let second = UnsafeRawPointer(lowBits + half * 64 + 32).loadUnaligned(as: SIMD16<UInt16>.self)
                let high = UnsafeRawPointer(highBits + half * 32).loadUnaligned(as: SIMD16<UInt16>.self)
                let highEven = high & 0x00FF
                let highOdd = high &>> 8
                let target = output + half * 128
                for part in 0..<4 {
                    let source = part % 2 == 0 ? first : second
                    let nibbleShift = SIMD16<UInt16>(repeating: part < 2 ? 0 : 4)
                    let highShift = SIMD16<UInt16>(repeating: UInt16(part * 2))
                    let even = ((source &>> nibbleShift) & 0x000F) | (((highEven &>> highShift) & 3) &<< 4)
                    let odd = ((source &>> (nibbleShift &+ 8)) & 0x000F) | (((highOdd &>> highShift) & 3) &<< 4)
                    IntegerLanes.store(even &- bias, odd &- bias, into: target + part * 32)
                }
            }
        }
    }
}
