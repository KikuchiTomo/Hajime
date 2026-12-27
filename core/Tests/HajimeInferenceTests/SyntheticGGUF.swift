import Foundation
@testable import HajimeInference

/// 試験の中で小さな GGUF(v3)を作る
struct SyntheticGGUF {
    enum Value {
        case uint32(UInt32)
        case int32(Int32)
        case float32(Float)
        case bool(Bool)
        case string(String)
        case strings([String])
        case floats([Float])
        case int32s([Int32])
    }

    struct Tensor {
        var name: String
        var shape: [Int]
        var type: TensorType
        var bytes: [UInt8]
    }

    var metadata: [(String, Value)] = []
    var tensors: [Tensor] = []
    var alignment = 32

    func data() -> Data {
        var out = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { out.append(contentsOf: $0) } }
        func u64(_ v: UInt64) { withUnsafeBytes(of: v.littleEndian) { out.append(contentsOf: $0) } }
        func string(_ s: String) {
            let bytes = Array(s.utf8)
            u64(UInt64(bytes.count))
            out.append(contentsOf: bytes)
        }
        u32(0x4655_4747)
        u32(3)
        u64(UInt64(tensors.count))
        u64(UInt64(metadata.count))
        for (key, value) in metadata {
            string(key)
            switch value {
            case .uint32(let v): u32(4); u32(v)
            case .int32(let v): u32(5); u32(UInt32(bitPattern: v))
            case .float32(let v): u32(6); u32(v.bitPattern)
            case .bool(let v): u32(7); out.append(v ? 1 : 0)
            case .string(let v): u32(8); string(v)
            case .strings(let v): u32(9); u32(8); u64(UInt64(v.count)); v.forEach(string)
            case .floats(let v): u32(9); u32(6); u64(UInt64(v.count)); v.forEach { u32($0.bitPattern) }
            case .int32s(let v): u32(9); u32(5); u64(UInt64(v.count)); v.forEach { u32(UInt32(bitPattern: $0)) }
            }
        }
        var offset = 0
        var offsets: [Int] = []
        for tensor in tensors {
            offset = (offset + alignment - 1) / alignment * alignment
            offsets.append(offset)
            offset += tensor.bytes.count
        }
        for (tensor, tensorOffset) in zip(tensors, offsets) {
            string(tensor.name)
            u32(UInt32(tensor.shape.count))
            tensor.shape.forEach { u64(UInt64($0)) }
            u32(tensor.type.rawValue)
            u64(UInt64(tensorOffset))
        }
        while out.count % alignment != 0 { out.append(0) }
        let dataStart = out.count
        for (tensor, tensorOffset) in zip(tensors, offsets) {
            while out.count < dataStart + tensorOffset { out.append(0) }
            out.append(contentsOf: tensor.bytes)
        }
        return out
    }
}

/// 決まった種から乱数を作る(試験を毎回同じにするため)
struct SeededRandom: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func float(in range: ClosedRange<Float>) -> Float { Float.random(in: range, using: &self) }
    mutating func byte() -> UInt8 { UInt8.random(in: 0...255, using: &self) }
}

/// 量子化したブロックを乱数で作る．尺度は小さな正の半精度にする
enum RandomBlocks {
    static func bytes(type: TensorType, elements: Int, random: inout SeededRandom) -> [UInt8] {
        var out: [UInt8] = []
        func half(_ value: Float) { let h = HalfPrecision.half(value); out.append(UInt8(h & 0xFF)); out.append(UInt8(h >> 8)) }
        func bytes(_ count: Int) { for _ in 0..<count { out.append(random.byte()) } }
        switch type {
        case .f32:
            for _ in 0..<elements { withUnsafeBytes(of: random.float(in: -1...1).bitPattern) { out.append(contentsOf: $0) } }
        case .f16:
            for _ in 0..<elements { half(random.float(in: -1...1)) }
        case .q8_0:
            for _ in 0..<(elements / 32) { half(random.float(in: 0.001...0.02)); bytes(32) }
        case .q4_0, .iq4_nl:
            for _ in 0..<(elements / 32) { half(random.float(in: 0.001...0.05)); bytes(16) }
        case .q5_0:
            for _ in 0..<(elements / 32) { half(random.float(in: 0.001...0.05)); bytes(20) }
        case .q5_1:
            for _ in 0..<(elements / 32) { half(random.float(in: 0.001...0.05)); half(random.float(in: -0.5...0)); bytes(20) }
        case .q4_K:
            for _ in 0..<(elements / 256) { half(random.float(in: 0.001...0.01)); half(random.float(in: 0.001...0.01)); bytes(140) }
        case .q6_K:
            for _ in 0..<(elements / 256) { bytes(208); half(random.float(in: 0.0005...0.003)) }
        }
        return out
    }
}

/// 試験用の単純な量子化(q8_0・q4_0．ggml の quantize_row_*_ref と同じ形)
enum SimpleQuantizer {
    static func quantize(_ values: [Float], type: TensorType) -> [UInt8] {
        var out: [UInt8] = []
        func half(_ value: Float) { let h = HalfPrecision.half(value); out.append(UInt8(h & 0xFF)); out.append(UInt8(h >> 8)) }
        for block in 0..<(values.count / 32) {
            let x = Array(values[(block * 32)..<((block + 1) * 32)])
            switch type {
            case .q8_0:
                let amax = x.map(abs).max() ?? 0
                let d = amax / 127
                let id: Float = d != 0 ? 1 / d : 0
                half(d)
                for v in x { out.append(UInt8(bitPattern: Int8((v * id).rounded()))) }
            case .q4_0:
                var maximum: Float = 0
                for v in x where abs(v) > abs(maximum) { maximum = v }
                let d = maximum / -8
                let id: Float = d != 0 ? 1 / d : 0
                half(d)
                for j in 0..<16 {
                    let low = UInt8(min(15, Int8(x[j] * id + 8.5)))
                    let high = UInt8(min(15, Int8(x[j + 16] * id + 8.5)))
                    out.append(low | high << 4)
                }
            default:
                preconditionFailure("試験の量子化は q8_0 と q4_0 だけ")
            }
        }
        return out
    }
}
