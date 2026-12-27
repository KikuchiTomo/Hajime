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
        // 候補をまとめて評価する(候補の頭の共通の部分は 1 つにまとめる．プロンプトの KV は組の間で残す)．
        // モデルが読める長さに収まらなければ，収まるように候補を前から組に分ける(1 つでも収まらない候補は採点しない)
        let continuations = texts.map { model.tokenizer.tokenize(Self.prepared($0), addSpecial: false, parseSpecial: false) + [endToken] }
        let room = session.contextLength - promptTokens.count
        var result = [Double?](repeating: nil, count: texts.count)
        var group: [Int] = []
        var used = 0
        func flush() {
            guard !group.isEmpty else { return }
            if let values = try? session.continuationLogProbabilities(prefix: promptTokens, continuations: group.map { continuations[$0] }) {
                for (index, tokens) in zip(group, values) {
                    let sum = tokens.reduce(0, +)
                    result[index] = sum.isFinite ? sum : nil
                }
            }
            group = []
            used = 0
        }
        for (index, tokens) in continuations.enumerated() where tokens.count <= room {
            if used + tokens.count > room { flush() }
            group.append(index)
            used += tokens.count
        }
        flush()
        return result
    }

    /// nihongoKit の語の分け方に合わせる(空白は和字の空白，改行は除く．Zenzai と同じ)
    private static func prepared(_ text: String) -> String {
        text.replacingOccurrences(of: " ", with: "\u{3000}").replacingOccurrences(of: "\n", with: "")
    }
}
