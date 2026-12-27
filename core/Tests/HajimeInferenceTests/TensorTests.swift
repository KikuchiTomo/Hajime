import Foundation
import Testing
import CInferenceKernels
@testable import HajimeInference

@Suite("半精度と量子化")
struct TensorTests {
    @Test("半精度のビットは単精度にして戻すと同じになる")
    func halfRoundTrip() {
        for bits in 0...0xFFFF {
            let half = UInt16(bits)
            let exponent = (half >> 10) & 0x1F
            if exponent == 0x1F && half & 0x3FF != 0 { continue }
            #expect(HalfPrecision.half(HalfPrecision.float(half)) == half)
        }
    }

    #if !(os(macOS) && arch(x86_64))
    @Test("単精度から半精度への丸めは Float16 と同じ(中間は偶数へ，非正規化数も)")
    func halfRoundingMatchesFloat16() {
        var random = SeededRandom(state: 1)
        var values: [Float] = [0, -0, 1, -1, 65504, 65519, 65520, 1e-8, 6.1e-5, 5.96e-8, 2.98e-8, 2.99e-8, 0.00006103515625]
        for _ in 0..<200_000 {
            let exponent = Float.random(in: -30...16, using: &random)
            values.append(Float.random(in: -1...1, using: &random) * Foundation.pow(2, exponent))
        }
        for value in values {
            #expect(HalfPrecision.half(value) == Float16(value).bitPattern, "\(value)")
        }
    }
    #endif

    @Test("8 個まとめた半精度の丸めと変換は 1 個ずつのものと同じ")
    func halfLanesMatchScalar() {
        var random = SeededRandom(state: 2)
        for _ in 0..<20_000 {
            var vector = SIMD8<Float>()
            for lane in 0..<8 {
                let exponent = Float.random(in: -30...15, using: &random)
                vector[lane] = Float.random(in: -1...1, using: &random) * Foundation.pow(2, exponent)
            }
            let rounded = HalfLanes.rounded(vector)
            for lane in 0..<8 { #expect(rounded[lane].bitPattern == HalfPrecision.rounded(vector[lane]).bitPattern) }
        }
        var halves = [UInt16](repeating: 0, count: 16)
        for start in stride(from: 0, to: 0x7C00, by: 16) {
            for index in 0..<16 { halves[index] = UInt16(start + index) | (index % 3 == 0 ? 0x8000 : 0) }
            let (even, odd) = halves.withUnsafeBufferPointer { HalfLanes.load($0.baseAddress!) }
            for lane in 0..<8 {
                #expect(even[lane].bitPattern == HalfPrecision.float(halves[lane * 2]).bitPattern)
                #expect(odd[lane].bitPattern == HalfPrecision.float(halves[lane * 2 + 1]).bitPattern)
            }
        }
    }

    @Test("8 個まとめた指数関数(ggml_v_expf の写し)は libm の exp とほぼ同じで，大きな値と小さな値も扱える")
    func vectorExponential() {
        var random = SeededRandom(state: 5)
        var worst: Float = 0
        for _ in 0..<20_000 {
            var x = SIMD8<Float>()
            for lane in 0..<8 { x[lane] = Float.random(in: -100...90, using: &random) }
            let y = VectorMath.exp(x)
            for lane in 0..<8 {
                let expected = Foundation.exp(Double(x[lane]))
                if expected < Double(Float.leastNormalMagnitude) || expected > Double(Float.greatestFiniteMagnitude) { continue }
                worst = max(worst, Float(abs(Double(y[lane]) - expected) / expected))
            }
        }
        #expect(worst < 1e-6)
        let edges = VectorMath.exp(SIMD8<Float>(0, -0.0, 1, -1, 200, -200, 88.7, -87.3))
        #expect(edges[0] == 1 && edges[1] == 1)
        #expect(edges[4] == .infinity && edges[5] == 0)
        #expect(abs(edges[2] - Float(Foundation.exp(1.0))) < 1e-6)
        let silu = VectorMath.silu(SIMD8<Float>(0, 1, -1, 10, -10, 50, -50, 3))
        #expect(abs(silu[1] - 1 / (1 + Foundation.exp(-1))) < 1e-6)
        #expect(silu[6] == -0 || abs(silu[6]) < 1e-18)
    }

    @Test("q4_K と q6_K を戻した値は ggml の並べ方の通り")
    func kQuantLayout() {
        var random = SeededRandom(state: 3)
        for type in [TensorType.q4_K, .q6_K] {
            let bytes = RandomBlocks.bytes(type: type, elements: 512, random: &random)
            let expected = type == .q4_K ? Self.referenceQ4_K(bytes, count: 512) : Self.referenceQ6_K(bytes, count: 512)
            var actual = [Float](repeating: 0, count: 512)
            bytes.withUnsafeBytes { raw in
                actual.withUnsafeMutableBufferPointer { Dequantization.row(type: type, source: raw.baseAddress!, count: 512, into: $0.baseAddress!) }
            }
            #expect(actual == expected)
        }
    }

    @Test("行列とベクトルの積は，戻した重みと戻した活性の積と同じ(Swift の道)", arguments: [
        TensorType.f32, .f16, .q8_0, .q4_0, .q5_0, .q5_1, .iq4_nl, .q4_K, .q6_K,
    ])
    func multiplyMatchesDequantized(type: TensorType) throws {
        var random = SeededRandom(state: UInt64(type.rawValue) + 10)
        let columns = 512
        let rows = 24
        // 行と列の数は 2 × 2 と 1 × 1 の両方の内積を通るように選ぶ
        let tokens = 5
        let bytes = RandomBlocks.bytes(type: type, elements: columns * rows, random: &random)
        let info = GGUFTensorInfo(name: "w", shape: [columns, rows], type: type, offset: 0, byteCount: bytes.count)
        let matrix = try WeightMatrix(info)
        var input = [Float](repeating: 0, count: tokens * columns)
        for index in input.indices { input[index] = random.float(in: -2...2) }
        input[3] = 7
        let buffer = ActivationBuffer(type: type.activationType, rows: tokens, columns: columns, kernel: .swiftFloat)
        input.withUnsafeBufferPointer { buffer.quantize($0.baseAddress!, rows: tokens, columns: columns, stride: columns) }
        var output = [Float](repeating: 0, count: tokens * rows)
        let scratch = RowScratch(columns: columns)
        bytes.withUnsafeBytes { raw in
            output.withUnsafeMutableBufferPointer {
                matrix.multiply(buffer, base: raw.baseAddress!, scratch: scratch, into: $0.baseAddress!, outputStride: rows)
            }
        }
        for row in 0..<rows {
            var weights = [Float](repeating: 0, count: columns)
            bytes.withUnsafeBytes { raw in
                weights.withUnsafeMutableBufferPointer { matrix.dequantizeRow(row, base: raw.baseAddress!, into: $0.baseAddress!) }
            }
            for token in 0..<tokens {
                let activation = Self.dequantized(buffer, token: token, columns: columns)
                var expected = 0.0
                for index in 0..<columns { expected += Double(weights[index]) * Double(activation[index]) }
                if type == .q5_1 {
                    // q5_1 の最小値 m の項は，活性の和の代わりに q8_1 の s(尺度 × 整数の和を半精度に丸めたもの)を使う(ggml と同じ)
                    for block in 0..<(columns / 32) {
                        let minimum = Double(bytes.withUnsafeBytes { raw in
                            HalfPrecision.float(raw.loadUnaligned(fromByteOffset: row * matrix.rowBytes + block * 24 + 2, as: UInt16.self))
                        })
                        let total = (0..<32).reduce(0.0) { $0 + Double(activation[block * 32 + $1]) }
                        expected += minimum * (Double(buffer.offsets[token * (columns / 32) + block]) - total)
                    }
                }
                let actual = Double(output[token * rows + row])
                #expect(abs(actual - expected) <= 1e-4 * max(1, abs(expected)), "\(type) \(row) \(token): \(actual) \(expected)")
                // 量子化する前の活性との積とは，活性の丸め(尺度の半分)の分しか違わない
                var exact = 0.0
                var bound = 1e-3
                let blockLength = type.activationType == .q8_K ? 256 : 32
                for index in 0..<columns {
                    exact += Double(weights[index]) * Double(input[token * columns + index])
                    if type.activationType != .f32 && type.activationType != .f16 {
                        let scale = buffer.scales[token * (columns / blockLength) + index / blockLength]
                        bound += abs(Double(weights[index])) * (abs(Double(scale)) * 0.501 + abs(Double(input[token * columns + index])) * 2e-3)
                    } else {
                        bound += abs(Double(weights[index]) * Double(input[token * columns + index])) * 1e-3
                    }
                }
                #expect(abs(actual - exact) <= bound, "\(type) \(row) \(token): \(actual) \(exact)")
            }
        }
    }

    @Test("どの道(Swift・C の汎用・C の AVX2)でも，行列とベクトルの積はビット単位で同じ", arguments: [
        TensorType.f32, .f16, .q8_0, .q4_0, .q5_0, .q5_1, .iq4_nl, .q4_K, .q6_K,
    ])
    func kernelsAgree(type: TensorType) throws {
        var random = SeededRandom(state: UInt64(type.rawValue) + 100)
        // 行と トークンの数は，4 つずつの組と端の両方を通るように選ぶ
        let columns = 1536, rows = 7, tokens = 6
        let bytes = RandomBlocks.bytes(type: type, elements: columns * rows, random: &random)
        let matrix = try WeightMatrix(GGUFTensorInfo(name: "w", shape: [columns, rows], type: type, offset: 0, byteCount: bytes.count))
        var input = (0..<(tokens * columns)).map { _ in random.float(in: -3...3) }
        // q8_K で絶対値の最も大きい値が正のもの・負のもの，すべて 0 のブロックも通す
        input[5] = 9
        input[columns + 300] = -9
        for index in 0..<256 { input[2 * columns + 512 + index] = 0 }
        var results: [MatrixKernel: [Float]] = [:]
        for kernel in MatrixKernel.available {
            let buffer = ActivationBuffer(type: type.activationType, rows: tokens, columns: columns, kernel: kernel)
            input.withUnsafeBufferPointer { buffer.quantize($0.baseAddress!, rows: tokens, columns: columns, stride: columns) }
            var output = [Float](repeating: 0, count: tokens * rows)
            bytes.withUnsafeBytes { raw in
                output.withUnsafeMutableBufferPointer {
                    matrix.multiply(buffer, base: raw.baseAddress!, scratch: RowScratch(columns: columns), into: $0.baseAddress!,
                                    outputStride: rows)
                }
            }
            results[kernel] = output
        }
        // AVX2 の道の 8 行ずつ並べ替えた重み(q4_K・q6_K．行の数が 8 の倍数でない端の組も通す)
        let packedBytes = hik_repacked_bytes(Int32(type.rawValue), Int32(rows), Int32(columns))
        if MatrixKernel.available.contains(.avx2), packedBytes > 0 {
            var packedMatrix = matrix
            packedMatrix.packedOffset = 0
            var packed = [UInt8](repeating: 0, count: packedBytes)
            bytes.withUnsafeBufferPointer { source in
                packed.withUnsafeMutableBytes { target in
                    _ = hik_repack(Int32(type.rawValue), source.baseAddress!, matrix.rowBytes, Int32(rows), Int32(columns), target.baseAddress!)
                }
            }
            let buffer = ActivationBuffer(type: type.activationType, rows: tokens, columns: columns, kernel: .avx2)
            input.withUnsafeBufferPointer { buffer.quantize($0.baseAddress!, rows: tokens, columns: columns, stride: columns) }
            var output = [Float](repeating: 0, count: tokens * rows)
            bytes.withUnsafeBytes { raw in
                packed.withUnsafeBytes { packedRaw in
                    output.withUnsafeMutableBufferPointer {
                        packedMatrix.multiply(buffer, base: raw.baseAddress!, packed: packedRaw.baseAddress!, scratch: RowScratch(columns: columns),
                                              into: $0.baseAddress!, outputStride: rows)
                    }
                }
            }
            results[.avx2] = nil
            #expect(output.map(\.bitPattern) == (results[.swiftFloat] ?? []).map(\.bitPattern), "\(type) 並べ替えた重み")
        }
        let reference = results[.swiftFloat] ?? []
        for (kernel, output) in results {
            #expect(output.map(\.bitPattern) == reference.map(\.bitPattern), "\(type) \(kernel)")
        }
    }

    @Test("C の道の半精度への変換は HalfPrecision.half と同じ(非正規化数・大きな値・端も)")
    func halvesAgree() {
        var random = SeededRandom(state: 7)
        var values: [Float] = [0, -0.0, 65504, 65519, 65520, 70000, -70000, .infinity, -.infinity, 6.1e-5, 5.96e-8, 2.98e-8]
        for _ in 0..<100_003 { values.append(Float.random(in: -1...1, using: &random) * Foundation.pow(2, Float.random(in: -30...17, using: &random))) }
        let expected = values.map { HalfPrecision.half($0) }
        for kernel in MatrixKernel.available where kernel != .swiftFloat {
            var actual = [UInt16](repeating: 0, count: values.count)
            values.withUnsafeBufferPointer { x in
                actual.withUnsafeMutableBufferPointer { hik_to_halves(x.baseAddress!, $0.baseAddress!, Int32(values.count), kernel.usesAVX2) }
            }
            #expect(actual == expected, "\(kernel)")
        }
    }

    @Test("SiLU と指数関数は，どの道でもビット単位で同じ")
    func vectorMathAgrees() {
        var random = SeededRandom(state: 6)
        let count = 4096 + 5
        var gates = (0..<count).map { _ in random.float(in: -100...100) }
        gates[0] = 0
        gates[1] = -0.0
        gates[2] = 95
        gates[3] = -95
        let ups = (0..<count).map { _ in random.float(in: -2...2) }
        var expected = gates
        // Swift の道(8 個ずつ VectorMath，端は libm)
        for start in stride(from: 0, to: count - count % 8, by: 8) {
            var x = SIMD8<Float>()
            var u = SIMD8<Float>()
            for lane in 0..<8 { x[lane] = gates[start + lane]; u[lane] = ups[start + lane] }
            let y = VectorMath.silu(x) * u
            for lane in 0..<8 { expected[start + lane] = y[lane] }
        }
        for index in (count - count % 8)..<count { expected[index] = gates[index] / (1 + Foundation.exp(-gates[index])) * ups[index] }
        for kernel in MatrixKernel.available where kernel != .swiftFloat {
            var actual = gates
            actual.withUnsafeMutableBufferPointer { gate in
                ups.withUnsafeBufferPointer { hik_silu_mul(gate.baseAddress!, $0.baseAddress!, Int32(count), kernel.usesAVX2) }
            }
            #expect(actual.map(\.bitPattern) == expected.map(\.bitPattern), "\(kernel)")
            let inputs = Array(gates.prefix(4096))
            var exponents = [Float](repeating: 0, count: 4096)
            inputs.withUnsafeBufferPointer { x in
                exponents.withUnsafeMutableBufferPointer { hik_exp(x.baseAddress!, $0.baseAddress!, 4096, kernel.usesAVX2) }
            }
            for start in stride(from: 0, to: 4096, by: 8) {
                var x = SIMD8<Float>()
                for lane in 0..<8 { x[lane] = inputs[start + lane] }
                let y = VectorMath.exp(x)
                for lane in 0..<8 { #expect(exponents[start + lane].bitPattern == y[lane].bitPattern) }
            }
        }
    }

    // MARK: - 試験の部品

    static func dequantized(_ buffer: ActivationBuffer, token: Int, columns: Int) -> [Float] {
        (0..<columns).map { index in
            switch buffer.type {
            case .f32, .f16:
                return buffer.values[token * columns + index]
            case .q8_0, .q8_1:
                let value = buffer.values[token * columns + (index / 32) * 32 + FloatKernels.laneIndex(index % 32)]
                return value * buffer.scales[token * (columns / 32) + index / 32]
            case .q8_K:
                let value = buffer.values[token * columns + (index / 32) * 32 + FloatKernels.laneIndex(index % 32)]
                return value * buffer.scales[token * (columns / 256) + index / 256]
            }
        }
    }

    /// ggml の dequantize_row_q4_K を書き写したもの
    static func referenceQ4_K(_ bytes: [UInt8], count: Int) -> [Float] {
        var y: [Float] = []
        for block in 0..<(count / 256) {
            let x = Array(bytes[(block * 144)..<((block + 1) * 144)])
            let d = HalfPrecision.float(UInt16(x[0]) | UInt16(x[1]) << 8)
            let dmin = HalfPrecision.float(UInt16(x[2]) | UInt16(x[3]) << 8)
            let scales = Array(x[4..<16])
            var q = 16
            var index = 0
            func scaleMin(_ j: Int) -> (UInt8, UInt8) {
                j < 4 ? (scales[j] & 63, scales[j + 4] & 63)
                    : ((scales[j + 4] & 0xF) | ((scales[j - 4] >> 6) << 4), (scales[j + 4] >> 4) | ((scales[j] >> 6) << 4))
            }
            for _ in stride(from: 0, to: 256, by: 64) {
                let (sc1, m1) = scaleMin(index)
                let (sc2, m2) = scaleMin(index + 1)
                let d1 = d * Float(sc1), min1 = dmin * Float(m1)
                let d2 = d * Float(sc2), min2 = dmin * Float(m2)
                for l in 0..<32 { y.append(d1 * Float(x[q + l] & 0xF) - min1) }
                for l in 0..<32 { y.append(d2 * Float(x[q + l] >> 4) - min2) }
                q += 32
                index += 2
            }
        }
        return y
    }

    /// ggml の dequantize_row_q6_K を書き写したもの
    static func referenceQ6_K(_ bytes: [UInt8], count: Int) -> [Float] {
        var y = [Float](repeating: 0, count: count)
        for block in 0..<(count / 256) {
            let x = Array(bytes[(block * 210)..<((block + 1) * 210)])
            let d = HalfPrecision.float(UInt16(x[208]) | UInt16(x[209]) << 8)
            var ql = 0, qh = 128, sc = 192, out = block * 256
            for _ in stride(from: 0, to: 256, by: 128) {
                for l in 0..<32 {
                    let isc = l / 16
                    let q1 = Int(Int8(truncatingIfNeeded: (x[ql + l] & 0xF) | ((x[qh + l] >> 0) & 3) << 4)) - 32
                    let q2 = Int(Int8(truncatingIfNeeded: (x[ql + l + 32] & 0xF) | ((x[qh + l] >> 2) & 3) << 4)) - 32
                    let q3 = Int(Int8(truncatingIfNeeded: (x[ql + l] >> 4) | ((x[qh + l] >> 4) & 3) << 4)) - 32
                    let q4 = Int(Int8(truncatingIfNeeded: (x[ql + l + 32] >> 4) | ((x[qh + l] >> 6) & 3) << 4)) - 32
                    func s(_ i: Int) -> Float { Float(Int8(bitPattern: x[sc + i])) }
                    y[out + l] = d * s(isc) * Float(q1)
                    y[out + l + 32] = d * s(isc + 2) * Float(q2)
                    y[out + l + 64] = d * s(isc + 4) * Float(q3)
                    y[out + l + 96] = d * s(isc + 6) * Float(q4)
                }
                out += 128
                ql += 64
                qh += 32
                sc += 8
            }
        }
        return y
    }
}
