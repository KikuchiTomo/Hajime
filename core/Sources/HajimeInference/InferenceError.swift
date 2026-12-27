/// 自作の推論エンジン(HajimeInference)のエラー．メッセージに入力の中身を入れない
public enum InferenceError: Error, Equatable, Sendable {
    /// ファイルを読めない
    case unreadable
    /// GGUF の形が合わない(壊れている，途中で切れている)
    case malformed(String)
    /// GGUF の版が対応していない
    case unsupportedVersion(UInt32)
    /// テンソルの型が対応していない(GGML の型の番号)
    case unsupportedTensorType(UInt32)
    /// モデルの形(構成)が対応していない
    case unsupportedModel(String)
    /// 要るテンソルが無いか，形が合わない
    case missingTensor(String)
    /// 語彙に無いトークンの番号
    case invalidToken(Int32)
    /// 文脈の長さ(KV のキャッシュ)を超える
    case contextOverflow(Int)
}
