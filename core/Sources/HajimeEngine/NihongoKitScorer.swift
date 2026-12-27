import Foundation
import HajimeDomain
import HajimeInference

/// 自作の推論エンジン(HajimeInference)で nihongoKit を動かし，仲裁役の候補の文を採点する．
///
/// プロンプトは nihongoKit を学ばせた形(Zenzai の v3 と同じ): [文脈の印 + 左の文脈] + 入力の印 + 読み(カタカナ) + 出力の印．
/// 表記ごとの点は log P(表記のトークン列, 出力の終わり「</s>」 | プロンプト)．プロンプトの計算は表記どうしで使い回す
public final class NihongoKitScorer: CandidateLanguageModel, @unchecked Sendable {
    // @unchecked Sendable: 推論の文脈(InferenceSession)は 1 本の推論の列(HajimeConverterEngine.inferenceQueue)からだけ使う
    private let model: LanguageModel
    private let session: InferenceSession
    private let endToken: Int32

    private static let inputTag = "\u{EE00}"
    private static let outputTag = "\u{EE01}"
    private static let contextTag = "\u{EE02}"

    public init(file: URL) throws {
        model = try LanguageModel(contentsOf: file)
        session = InferenceSession(model: model)
        // nihongoKit は語彙の「</s>」で出力を終える(GGUF の eos と別の番号のことがある)．無ければ eos
        endToken = model.tokenizer.token(of: Array("</s>".utf8)) ?? model.tokenizer.eosToken
    }

    public func logProbabilities(of texts: [String], reading: String, leftContext: String) -> [Double?] {
        let left = String(leftContext.suffix(DefaultSettings.maximumLeftContextLength))
        var prompt = left.isEmpty ? "" : Self.contextTag + left
        prompt += Self.inputTag + KanaWidth.katakana(from: reading) + Self.outputTag
        let promptTokens = model.tokenizer.tokenize(Self.prepared(prompt), addSpecial: true, parseSpecial: false)
        guard !promptTokens.isEmpty else { return texts.map { _ in nil } }
        return texts.map { text in
            let tokens = promptTokens + model.tokenizer.tokenize(Self.prepared(text), addSpecial: false, parseSpecial: false) + [endToken]
            guard tokens.count <= session.contextLength,
                  let values = try? session.tokenLogProbabilities(for: tokens, from: promptTokens.count - 1) else { return nil }
            let sum = values.reduce(0, +)
            return sum.isFinite ? sum : nil
        }
    }

    /// nihongoKit の語の分け方に合わせる(空白は和字の空白，改行は除く．Zenzai と同じ)
    private static func prepared(_ text: String) -> String {
        text.replacingOccurrences(of: " ", with: "\u{3000}").replacingOccurrences(of: "\n", with: "")
    }
}
