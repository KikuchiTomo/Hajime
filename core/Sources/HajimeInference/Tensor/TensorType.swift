/// テンソルの要素の型(GGML の型の番号)．並べ方は ggml の ggml-common.h と同じ
public enum TensorType: UInt32, Sendable, CaseIterable {
    case f32 = 0
    case f16 = 1
    case q4_0 = 2
    case q5_0 = 6
    case q5_1 = 7
    case q8_0 = 8
    case q4_K = 12
    case q6_K = 14
    case iq4_nl = 20

    /// 1 つのブロックに入る要素の数
    public var blockLength: Int {
        switch self {
        case .f32, .f16: 1
        case .q4_0, .q5_0, .q5_1, .q8_0, .iq4_nl: 32
        case .q4_K, .q6_K: 256
        }
    }

    /// 1 つのブロックのバイト数
    public var blockBytes: Int {
        switch self {
        case .f32: 4
        case .f16: 2
        // d(半精度) + 4 ビット × 32
        case .q4_0, .iq4_nl: 18
        // d + 上位のビット 4 バイト + 4 ビット × 32
        case .q5_0: 22
        // d + m + 上位のビット 4 バイト + 4 ビット × 32
        case .q5_1: 24
        // d + 8 ビット × 32
        case .q8_0: 34
        // d + dmin + 尺度 12 バイト + 4 ビット × 256
        case .q4_K: 144
        // 下位 4 ビット 128 バイト + 上位 2 ビット 64 バイト + 尺度 16 バイト + d
        case .q6_K: 210
        }
    }

    /// 行列とベクトルの積で，活性(入力のベクトル)を何の型にしてから内積をとるか(ggml の vec_dot_type と同じ)
    var activationType: ActivationType {
        switch self {
        case .f32: .f32
        case .f16: .f16
        case .q4_0, .q5_0, .q8_0, .iq4_nl: .q8_0
        case .q5_1: .q8_1
        case .q4_K, .q6_K: .q8_K
        }
    }

    /// 要素の数から，行のバイト数を求める．ブロックの長さで割り切れなければ nil
    func rowBytes(elements: Int) -> Int? {
        guard elements % blockLength == 0 else { return nil }
        return elements / blockLength * blockBytes
    }
}

/// 活性を量子化する型(ggml の vec_dot_type)
enum ActivationType: Hashable, Sendable {
    case f32
    case f16
    /// 32 個ごとに尺度(半精度)と 8 ビットの整数
    case q8_0
    /// q8_0 に，尺度 × 整数の和(半精度)を足したもの
    case q8_1
    /// 256 個ごとに尺度(単精度)と 8 ビットの整数と，16 個ごとの整数の和
    case q8_K
}
