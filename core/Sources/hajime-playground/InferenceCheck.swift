import Foundation
import HajimeInference

/// --inference-check <GGUF> <文のファイル>: 自作の推論(HajimeInference)で文を採点し，1 スレッドでの速さ(1 秒あたりのトークン)を測る．
///
/// 文のファイルは 1 行 1 文か，「読み<TAB>表記」の TSV．TSV の行からは，nihongoKit のプロンプトの形
/// (入力の印 U+EE00 + 読みのカタカナ + 出力の印 U+EE01 + 表記)と，表記だけの文の 2 つを作る．
/// 文は空白を和字の空白にし，改行を除いてからトークンにする．文の中身は出さない
/// 付けられるもの: --limit <文の数>，--rounds <速さを測る回数(既定 3)>
enum InferenceCheck {
    static func run(modelPath: String, textPath: String, limit: Int?, rounds: Int) throws {
        let texts = try loadTexts(textPath, limit: limit)
        print("文: \(texts.count)")
        let loadStart = Date()
        let model = try LanguageModel(contentsOf: URL(fileURLWithPath: modelPath))
        print(String(format: "自作の推論: 読み込み %.1f ms", Date().timeIntervalSince(loadStart) * 1000))
        let session = InferenceSession(model: model)
        let ownTokens = texts.map { model.tokenizer.tokenize($0, addSpecial: true, parseSpecial: false) }
        measureSpeed(session: session, tokens: ownTokens, rounds: rounds)
    }

    static func loadTexts(_ path: String, limit: Int?) throws -> [String] {
        let content = try String(contentsOfFile: path, encoding: .utf8)
        var texts: [String] = []
        for line in content.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            if fields.count >= 2 {
                let reading = String(fields[0]), surface = String(fields[1])
                texts.append("\u{EE00}" + katakana(reading) + "\u{EE01}" + surface)
                texts.append(surface)
            } else if !line.isEmpty {
                texts.append(String(line))
            }
            if let limit, texts.count >= limit { break }
        }
        // nihongoKit を学ばせた文と同じ形にする
        return texts.map { $0.replacingOccurrences(of: " ", with: "\u{3000}").replacingOccurrences(of: "\n", with: "") }
    }

    /// ひらがなをカタカナにする(nihongoKit のプロンプトの読みはカタカナ)
    static func katakana(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { scalar in
            (0x3041...0x3096).contains(scalar.value) || (0x309D...0x309E).contains(scalar.value)
                ? Unicode.Scalar(scalar.value + 0x60) ?? scalar : scalar
        }))
    }

    /// 速さ．ほかのプロセスが CPU を使っていても比べられるよう，経過時間ではなくこのプロセスの CPU 時間(clock)で測り，
    /// 最も短い回をとる(1 スレッド)
    static func measureSpeed(session: InferenceSession, tokens: [[Int32]], rounds: Int) {
        let total = tokens.reduce(0) { $0 + $1.count }
        func seconds(_ body: () -> Void) -> Double {
            let start = clock()
            body()
            return Double(clock() - start) / Double(CLOCKS_PER_SEC)
        }
        for (label, allLogits) in [("すべての位置のロジット", true), ("最後の位置のロジットだけ", false)] {
            var ownBest = Double.infinity
            for _ in 0..<max(1, rounds) {
                ownBest = min(ownBest, seconds {
                    for sequence in tokens where !sequence.isEmpty {
                        session.reset()
                        _ = try? session.logits(for: sequence, from: allLogits ? 0 : sequence.count - 1)
                    }
                })
            }
            print(String(format: "速さ(%@): 自作 %.0f トークン/秒", label, Double(total) / ownBest))
        }
    }
}

