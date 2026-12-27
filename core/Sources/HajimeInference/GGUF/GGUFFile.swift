import Foundation

/// GGUF の鍵に付いた値
public enum GGUFValue: Sendable, Equatable {
    case unsigned(UInt64)
    case signed(Int64)
    case float(Double)
    case bool(Bool)
    /// 文字列はバイトのまま持つ(語彙の比べはバイトで行うため．UTF-8 として正しくないものも変えない)
    case string([UInt8])
    case array([GGUFValue])

    public var integer: Int? {
        switch self {
        case .unsigned(let value): Int(exactly: value)
        case .signed(let value): Int(exactly: value)
        default: nil
        }
    }

    public var number: Double? {
        switch self {
        case .unsigned(let value): Double(value)
        case .signed(let value): Double(value)
        case .float(let value): value
        default: nil
        }
    }

    public var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    public var text: String? {
        if case .string(let bytes) = self { return String(decoding: bytes, as: UTF8.self) }
        return nil
    }

    public var bytes: [UInt8]? {
        if case .string(let bytes) = self { return bytes }
        return nil
    }

    public var elements: [GGUFValue]? {
        if case .array(let values) = self { return values }
        return nil
    }
}

/// GGUF のテンソルの名前・形・型・位置
public struct GGUFTensorInfo: Sendable, Equatable {
    public var name: String
    /// 形(ggml の ne の順．先頭が最も内側の次元)
    public var shape: [Int]
    public var type: TensorType
    /// ファイルの先頭からのバイトの位置
    public var offset: Int
    public var byteCount: Int

    public var elementCount: Int { shape.reduce(1, *) }
}

/// GGUF(v2・v3)のファイル．ファイルは写像して読み，テンソルの中身は写しをとらない
public struct GGUFFile: Sendable {
    public let version: UInt32
    public let metadata: [String: GGUFValue]
    public let tensors: [String: GGUFTensorInfo]
    /// テンソルの名前の順(ファイルに書かれた順)
    public let tensorNames: [String]
    /// ファイルの中身(写像)
    public let data: Data

    public init(contentsOf url: URL) throws(InferenceError) {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { throw .unreadable }
        try self.init(data: data)
    }

    public init(data: Data) throws(InferenceError) {
        self.data = data
        let parsed: Result<Parsed, InferenceError> = data.withUnsafeBytes { raw in
            var reader = GGUFReader(bytes: raw)
            do throws(InferenceError) {
                return .success(try reader.parse())
            } catch {
                return .failure(error)
            }
        }
        let header = try parsed.get()
        version = header.version
        metadata = header.metadata
        tensorNames = header.tensors.map(\.name)
        var table: [String: GGUFTensorInfo] = [:]
        for tensor in header.tensors {
            guard tensor.offset + tensor.byteCount <= data.count else { throw .malformed("テンソルがファイルの外にある") }
            table[tensor.name] = tensor
        }
        tensors = table
    }

    public subscript(key: String) -> GGUFValue? { metadata[key] }

    struct Parsed {
        var version: UInt32
        var metadata: [String: GGUFValue]
        var tensors: [GGUFTensorInfo]
    }
}

/// GGUF の頭を先頭から読む
private struct GGUFReader {
    let bytes: UnsafeRawBufferPointer
    var position = 0

    init(bytes: UnsafeRawBufferPointer) {
        self.bytes = bytes
    }

    mutating func parse() throws(InferenceError) -> GGUFFile.Parsed {
        let magic: UInt32 = try read()
        // "GGUF" をリトルエンディアンで読んだ値
        guard magic == 0x4655_4747 else { throw .malformed("GGUF ではない") }
        let version: UInt32 = try read()
        guard version == 2 || version == 3 else { throw .unsupportedVersion(version) }
        let tensorCount = try count()
        let keyCount = try count()
        var metadata: [String: GGUFValue] = [:]
        for _ in 0..<keyCount {
            let key = String(decoding: try string(), as: UTF8.self)
            let type: UInt32 = try read()
            metadata[key] = try value(type: type, depth: 0)
        }
        var infos: [(name: String, shape: [Int], type: UInt32, offset: UInt64)] = []
        for _ in 0..<tensorCount {
            let name = String(decoding: try string(), as: UTF8.self)
            let dimensionCount: UInt32 = try read()
            guard dimensionCount <= 4 else { throw .malformed("テンソルの次元が多すぎる") }
            var shape: [Int] = []
            for _ in 0..<dimensionCount {
                let dimension: UInt64 = try read()
                guard let value = Int(exactly: dimension), value >= 0 else { throw .malformed("テンソルの形が大きすぎる") }
                shape.append(value)
            }
            let type: UInt32 = try read()
            let offset: UInt64 = try read()
            infos.append((name, shape, type, offset))
        }
        let alignment = metadata["general.alignment"]?.integer ?? 32
        guard alignment > 0, alignment & (alignment - 1) == 0 else { throw .malformed("境の大きさが 2 のべきでない") }
        let dataStart = (position + alignment - 1) / alignment * alignment
        var tensors: [GGUFTensorInfo] = []
        for info in infos {
            guard let type = TensorType(rawValue: info.type) else { throw .unsupportedTensorType(info.type) }
            let elements = info.shape.reduce(1) { $0.multipliedReportingOverflow(by: $1).partialValue }
            guard let inner = info.shape.first, let rowBytes = type.rowBytes(elements: inner) else {
                throw .malformed("テンソルの形がブロックの長さに合わない")
            }
            let rows = inner == 0 ? 0 : elements / inner
            guard let relative = Int(exactly: info.offset) else { throw .malformed("テンソルの位置が大きすぎる") }
            tensors.append(GGUFTensorInfo(name: info.name, shape: info.shape, type: type, offset: dataStart + relative, byteCount: rowBytes * rows))
        }
        return GGUFFile.Parsed(version: version, metadata: metadata, tensors: tensors)
    }

    private mutating func read<T: FixedWidthInteger>() throws(InferenceError) -> T {
        let size = MemoryLayout<T>.size
        guard position + size <= bytes.count else { throw .malformed("途中で切れている") }
        let value = bytes.loadUnaligned(fromByteOffset: position, as: T.self)
        position += size
        return T(littleEndian: value)
    }

    private mutating func count() throws(InferenceError) -> Int {
        let value: UInt64 = try read()
        // 残りのバイトより多い数は壊れている(大きな配列を確保しないため)
        guard let count = Int(exactly: value), count <= bytes.count - position else { throw .malformed("数が大きすぎる") }
        return count
    }

    private mutating func string() throws(InferenceError) -> [UInt8] {
        let length = try count()
        let result = Array(bytes[position..<(position + length)])
        position += length
        return result
    }

    private mutating func value(type: UInt32, depth: Int) throws(InferenceError) -> GGUFValue {
        switch type {
        case 0: return .unsigned(UInt64(try read() as UInt8))
        case 1: return .signed(Int64(try read() as Int8))
        case 2: return .unsigned(UInt64(try read() as UInt16))
        case 3: return .signed(Int64(try read() as Int16))
        case 4: return .unsigned(UInt64(try read() as UInt32))
        case 5: return .signed(Int64(try read() as Int32))
        case 6: return .float(Double(Float(bitPattern: try read() as UInt32)))
        case 7: return .bool((try read() as UInt8) != 0)
        case 8: return .string(try string())
        case 9:
            guard depth == 0 else { throw .malformed("配列の中の配列") }
            let elementType: UInt32 = try read()
            let length = try count()
            var values: [GGUFValue] = []
            values.reserveCapacity(length)
            for _ in 0..<length {
                values.append(try value(type: elementType, depth: depth + 1))
            }
            return .array(values)
        case 10: return .unsigned(try read() as UInt64)
        case 11: return .signed(try read() as Int64)
        case 12: return .float(Double(bitPattern: try read() as UInt64))
        default: throw .malformed("値の型が分からない")
        }
    }
}
