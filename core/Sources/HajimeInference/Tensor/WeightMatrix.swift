import CInferenceKernels

/// 行列とベクトルの積と，SiLU・指数関数を計算する道．どの道でも結果はビット単位で同じ(整数の和は正確で，単精度の計算の順と FMA の使い方が同じ)
public enum MatrixKernel: Sendable, Equatable, CaseIterable {
    /// Swift の SIMD で，整数を単精度で表して FMA で足す(FloatKernels)
    case swiftFloat
    /// C の汎用の道(どの CPU でも動く．FMA は libm の fmaf)
    case portable
    /// C の AVX2 の道(x86 で AVX2・FMA・F16C がある CPU だけ)
    case avx2
    /// arm64 の C の NEON の道(行列とベクトルの積と活性の量子化．注意・SiLU などは Swift の道)
    case neon
    /// neon と同じで，8 ビットの内積の命令 sdot を使う(DotProd のある CPU だけ)
    case neonDotProduct

    /// この CPU で速い道．x86 は cpuid で AVX2 の有無を，arm64 は sdot の有無を実行時に見て選ぶ
    /// (どちらも無い CPU では汎用の道か NEON の道で，同じ結果を出す)
    public static let preferred: MatrixKernel = {
        #if arch(x86_64)
        return hik_has_avx2() != 0 ? .avx2 : .portable
        #elseif arch(arm64)
        return hik_has_dotprod() != 0 ? .neonDotProduct : .neon
        #else
        return .portable
        #endif
    }()

    /// この CPU で使える道
    public static let available: [MatrixKernel] = {
        var kernels: [MatrixKernel] = [.swiftFloat, .portable]
        if hik_has_avx2() != 0 { kernels.append(.avx2) }
        #if arch(arm64)
        kernels.append(.neon)
        if hik_has_dotprod() != 0 { kernels.append(.neonDotProduct) }
        #endif
        return kernels
    }()

    /// C の行列とベクトルの積の道の番号(HIK_PATH_*)
    var path: Int32 {
        switch self {
        case .swiftFloat, .portable: Int32(HIK_PATH_PORTABLE)
        case .avx2: Int32(HIK_PATH_AVX2)
        case .neon: Int32(HIK_PATH_NEON)
        case .neonDotProduct: Int32(HIK_PATH_NEON_DOTPROD)
        }
    }

    /// 注意・SiLU・指数関数・半精度への変換を C で求めるか(汎用の道と AVX2 の道．NEON の道は Swift の SIMD のまま)
    var usesCMath: Bool { self == .portable || self == .avx2 }

    /// C の補助の計算で AVX2 を使うか
    var usesAVX2: Int32 { self == .avx2 ? 1 : 0 }
}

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
    /// 8 行ずつ並べ替えた重み(LanguageModel.packed の中の位置)．AVX2 の道で使う．並べ替えていなければ nil
    var packedOffset: Int?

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
    /// 量子化した型は，C の道では重みを広げずに 8 ビットの整数のまま活性と内積をとり，Swift の道では重みを単精度に広げて FMA で足す
    func multiply(_ input: ActivationBuffer, base: UnsafeRawPointer, packed: UnsafeRawPointer? = nil, scratch: RowScratch,
                  into output: UnsafeMutablePointer<Float>, outputStride: Int) {
        precondition(input.columns == columns && input.type == type.activationType, "活性の形が重みと合わない")
        if input.kernel == .avx2, let packedOffset, let packed {
            let status = hik_mul_mat_repacked(Int32(type.rawValue), packed + packedOffset, Int32(rows), Int32(columns), input.blocks,
                                              Int32(input.rows), output, Int32(outputStride))
            precondition(status == 0, "並べ替えた重みの道が対応していない型")
            return
        }
        if input.kernel != .swiftFloat, type != .f32, type != .f16 {
            let status = hik_mul_mat(Int32(type.rawValue), (base + offset).assumingMemoryBound(to: UInt8.self), rowBytes,
                                     Int32(rows), Int32(columns), input.blocks, Int32(input.rows), output, Int32(outputStride),
                                     input.kernel.path)
            precondition(status == 0, "C の道が対応していない型")
            return
        }
        multiplyFloat(input, base: base, scratch: scratch, into: output, outputStride: outputStride)
    }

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
}

/// 重みの行を広げておく場所(推論の文脈ごとに 1 つ持つ．Swift の道と f32・f16 の重みが使う)
final class RowScratch {
    let capacity: Int
    /// 32 個のブロックの型の尺度 d と q5_1 の m(枠ごと)
    let blockScales: UnsafeMutablePointer<Float>
    let blockMinimums: UnsafeMutablePointer<Float>
    /// K の型の 256 個ごとの d と dmin(枠ごと)
    let superScales: UnsafeMutablePointer<Float>
    let superMinimums: UnsafeMutablePointer<Float>
    /// q4_K の 32 個ごとの最小値(6 ビット．枠ごと)
    let subMinimums: UnsafeMutablePointer<Int32>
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
        let slots = Self.floatSlots
        blockScales = .allocate(capacity: blocks * slots)
        blockMinimums = .allocate(capacity: blocks * slots)
        superScales = .allocate(capacity: superCapacity * slots)
        superMinimums = .allocate(capacity: superCapacity * slots)
        subMinimums = .allocate(capacity: blocks * slots)
        floatLanes = .allocate(capacity: columns * slots)
        iq4FloatValues = .allocate(capacity: 16)
        for (index, value) in Self.iq4Values.enumerated() { iq4FloatValues[index] = Float(value) }
    }

    deinit {
        floatLanes.deallocate()
        iq4FloatValues.deallocate()
        blockScales.deallocate()
        blockMinimums.deallocate()
        superScales.deallocate()
        superMinimums.deallocate()
        subMinimums.deallocate()
    }

    /// iq4_nl の 16 の値(ggml の kvalues_iq4nl)
    static let iq4Values: [Int16] = [-127, -104, -83, -65, -49, -35, -22, -10, 1, 13, 25, 38, 53, 69, 89, 113]
}
