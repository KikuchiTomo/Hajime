/// 量子化した行を単精度に戻す(ggml の dequantize_row_* と同じ計算の順)．埋め込みの行を引くのと，f16 の重みに使う
enum Dequantization {
    static func row(type: TensorType, source: UnsafeRawPointer, count: Int, into output: UnsafeMutablePointer<Float>) {
        switch type {
        case .f32:
            for index in 0..<count { output[index] = source.loadUnaligned(fromByteOffset: index * 4, as: Float.self) }
        case .f16:
            for index in 0..<count { output[index] = HalfPrecision.float(source.loadUnaligned(fromByteOffset: index * 2, as: UInt16.self)) }
        case .q8_0:
            for block in 0..<(count / 32) {
                let pointer = source + block * 34
                let scale = HalfPrecision.float(pointer.loadUnaligned(as: UInt16.self))
                for index in 0..<32 {
                    output[block * 32 + index] = Float(pointer.load(fromByteOffset: 2 + index, as: Int8.self)) * scale
                }
            }
        case .q4_0, .iq4_nl:
            for block in 0..<(count / 32) {
                let pointer = source + block * 18
                let scale = HalfPrecision.float(pointer.loadUnaligned(as: UInt16.self))
                let values = (pointer + 2).assumingMemoryBound(to: UInt8.self)
                for index in 0..<16 {
                    let (low, high): (Float, Float) = type == .q4_0
                        ? (Float(Int(values[index] & 0x0F) - 8), Float(Int(values[index] >> 4) - 8))
                        : (Float(RowScratch.iq4Values[Int(values[index] & 0x0F)]), Float(RowScratch.iq4Values[Int(values[index] >> 4)]))
                    output[block * 32 + index] = low * scale
                    output[block * 32 + index + 16] = high * scale
                }
            }
        case .q5_0, .q5_1:
            let bytes = type.blockBytes
            for block in 0..<(count / 32) {
                let pointer = source + block * bytes
                let scale = HalfPrecision.float(pointer.loadUnaligned(as: UInt16.self))
                let minimum = type == .q5_1 ? HalfPrecision.float((pointer + 2).loadUnaligned(as: UInt16.self)) : 0
                let headerBytes = type == .q5_1 ? 4 : 2
                let high = (pointer + headerBytes).loadUnaligned(as: UInt32.self).littleEndian
                let values = (pointer + headerBytes + 4).assumingMemoryBound(to: UInt8.self)
                let bias = type == .q5_1 ? 0 : 16
                for index in 0..<16 {
                    let low = Int(values[index] & 0x0F) | Int((high >> UInt32(index)) & 1) << 4
                    let upper = Int(values[index] >> 4) | Int((high >> UInt32(index + 16)) & 1) << 4
                    if type == .q5_1 {
                        output[block * 32 + index] = Float(low) * scale + minimum
                        output[block * 32 + index + 16] = Float(upper) * scale + minimum
                    } else {
                        output[block * 32 + index] = Float(low - bias) * scale
                        output[block * 32 + index + 16] = Float(upper - bias) * scale
                    }
                }
            }
        case .q4_K:
            for superBlock in 0..<(count / 256) {
                let pointer = source + superBlock * 144
                let scale = HalfPrecision.float(pointer.loadUnaligned(as: UInt16.self))
                let minimum = HalfPrecision.float((pointer + 2).loadUnaligned(as: UInt16.self))
                let scales = (pointer + 4).assumingMemoryBound(to: UInt8.self)
                let values = (pointer + 16).assumingMemoryBound(to: UInt8.self)
                var y = output + superBlock * 256
                for chunk in 0..<4 {
                    let (scale1, minimum1) = q4_KScaleAndMinimum(chunk * 2, scales)
                    let (scale2, minimum2) = q4_KScaleAndMinimum(chunk * 2 + 1, scales)
                    let d1 = scale * Float(scale1), m1 = minimum * Float(minimum1)
                    let d2 = scale * Float(scale2), m2 = minimum * Float(minimum2)
                    let q = values + chunk * 32
                    for index in 0..<32 { y[index] = d1 * Float(q[index] & 0x0F) - m1 }
                    for index in 0..<32 { y[32 + index] = d2 * Float(q[index] >> 4) - m2 }
                    y += 64
                }
            }
        case .q6_K:
            for superBlock in 0..<(count / 256) {
                let pointer = source + superBlock * 210
                let scale = HalfPrecision.float((pointer + 208).loadUnaligned(as: UInt16.self))
                for half in 0..<2 {
                    let ql = (pointer + half * 64).assumingMemoryBound(to: UInt8.self)
                    let qh = (pointer + 128 + half * 32).assumingMemoryBound(to: UInt8.self)
                    let scales = pointer + 192 + half * 8
                    let y = output + superBlock * 256 + half * 128
                    for index in 0..<32 {
                        let group = index / 16
                        func scaleAt(_ offset: Int) -> Float { Float(scales.load(fromByteOffset: group + offset, as: Int8.self)) }
                        let q1 = Int(ql[index] & 0x0F) | Int((qh[index] >> 0) & 3) << 4
                        let q2 = Int(ql[index + 32] & 0x0F) | Int((qh[index] >> 2) & 3) << 4
                        let q3 = Int(ql[index] >> 4) | Int((qh[index] >> 4) & 3) << 4
                        let q4 = Int(ql[index + 32] >> 4) | Int((qh[index] >> 6) & 3) << 4
                        y[index] = scale * scaleAt(0) * Float(q1 - 32)
                        y[index + 32] = scale * scaleAt(2) * Float(q2 - 32)
                        y[index + 64] = scale * scaleAt(4) * Float(q3 - 32)
                        y[index + 96] = scale * scaleAt(6) * Float(q4 - 32)
                    }
                }
            }
        }
    }

    /// q4_K の 32 個ごとの尺度と最小値(6 ビットずつ 12 バイトに詰めたもの．ggml の get_scale_min_k4)
    @inline(__always)
    static func q4_KScaleAndMinimum(_ index: Int, _ bytes: UnsafePointer<UInt8>) -> (UInt8, UInt8) {
        if index < 4 {
            return (bytes[index] & 63, bytes[index + 4] & 63)
        }
        return ((bytes[index + 4] & 0x0F) | ((bytes[index - 4] >> 6) << 4),
                (bytes[index + 4] >> 4) | ((bytes[index] >> 6) << 4))
    }
}
