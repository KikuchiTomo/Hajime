import Foundation
import HajimeInference
#if canImport(llama)
import llama
#endif

/// --inference-check <GGUF> <文のファイル>: 自作の推論(HajimeInference)と llama.cpp(今の Zenzai の道)で同じ文を採点して比べる．
///
/// 文のファイルは 1 行 1 文か，「読み<TAB>表記」の TSV．TSV の行からは，Zenzai の v3 のプロンプトの形
/// (入力の印 U+EE00 + 読みのカタカナ + 出力の印 U+EE01 + 表記)と，表記だけの文の 2 つを作る．
/// 文は Zenzai と同じく，空白を和字の空白にし，改行を除いてからトークンにする．
/// 出すもの: (a) トークンの並びが全部同じか，(b) 各位置の次のトークンの対数確率の差(最大・中央値)と，各位置の log softmax 全体の差の最大，
/// (c) 1 スレッドでの速さ(1 秒あたりのトークン)．文の中身は出さない
/// 付けられるもの: --limit <文の数>，--rounds <速さを測る回数(既定 3)>，--llama-cpu <llama.cpp の CPU の版(haswell，sse42 など．Linux)>
enum InferenceCheck {
    static func run(modelPath: String, textPath: String, limit: Int?, rounds: Int, llamaCPU: String?) throws {
        let texts = try loadTexts(textPath, limit: limit)
        print("文: \(texts.count)")
        let loadStart = Date()
        let model = try LanguageModel(contentsOf: URL(fileURLWithPath: modelPath))
        print(String(format: "自作の推論: 読み込み %.1f ms", Date().timeIntervalSince(loadStart) * 1000))
        let session = InferenceSession(model: model)
        let ownTokens = texts.map { model.tokenizer.tokenize($0, addSpecial: true, parseSpecial: false) }
        #if canImport(llama)
        let reference = try LlamaReference(path: modelPath, cpuVariant: llamaCPU)
        compareTokens(own: model.tokenizer, reference: reference, texts: texts)
        compareProbabilities(session: session, reference: reference, tokens: ownTokens)
        measureSpeed(session: session, reference: reference, tokens: ownTokens, rounds: rounds)
        measureCandidates(model: model, session: session, reference: reference, cases: try loadCases(textPath, limit: limit), rounds: rounds)
        #else
        print("llama.cpp が無い組み立てなので，自作の推論の速さだけを測ります")
        measureSpeed(session: session, reference: nil, tokens: ownTokens, rounds: rounds)
        #endif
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
        // Zenzai の preprocessText と同じ
        return texts.map { $0.replacingOccurrences(of: " ", with: "\u{3000}").replacingOccurrences(of: "\n", with: "") }
    }

    /// 候補の採点の試し: TSV の行ごとに，プロンプト(入力の印 + 読み + 出力の印)と，候補 5 個(その行と続く 4 行の表記)
    static func loadCases(_ path: String, limit: Int?) throws -> [(prompt: String, candidates: [String])] {
        let content = try String(contentsOfFile: path, encoding: .utf8)
        var rows: [(String, String)] = []
        for line in content.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
            if fields.count >= 2 { rows.append((String(fields[0]), String(fields[1]))) }
        }
        let count = min(rows.count, (limit ?? rows.count * 2) / 2)
        func prepared(_ text: String) -> String {
            text.replacingOccurrences(of: " ", with: "\u{3000}").replacingOccurrences(of: "\n", with: "")
        }
        return (0..<count).map { index in
            let prompt = prepared("\u{EE00}" + katakana(rows[index].0) + "\u{EE01}")
            let candidates = (0..<5).map { prepared(rows[(index + $0) % rows.count].1) }
            return (prompt, candidates)
        }
    }

    /// ひらがなをカタカナにする(Zenzai のプロンプトの読みはカタカナ)
    static func katakana(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { scalar in
            (0x3041...0x3096).contains(scalar.value) || (0x309D...0x309E).contains(scalar.value)
                ? Unicode.Scalar(scalar.value + 0x60) ?? scalar : scalar
        }))
    }

    static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted.count % 2 == 1 ? sorted[sorted.count / 2] : (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
    }

    #if canImport(llama)
    static func compareTokens(own: SentencePieceTokenizer, reference: LlamaReference, texts: [String]) {
        for addSpecial in [false, true] {
            var mismatched: [Int] = []
            var count = 0
            for (index, text) in texts.enumerated() {
                let mine = own.tokenize(text, addSpecial: addSpecial, parseSpecial: false)
                let theirs = reference.tokenize(text, addSpecial: addSpecial)
                count += theirs.count
                if mine != theirs { mismatched.append(index) }
            }
            print("トークン(add_special = \(addSpecial)): \(texts.count - mismatched.count) / \(texts.count) 文が同じ(トークン \(count))"
                + (mismatched.isEmpty ? "" : "．違う文の番号: \(mismatched.prefix(20).map(String.init).joined(separator: ","))"))
        }
    }

    static func compareProbabilities(session: InferenceSession, reference: LlamaReference, tokens: [[Int32]]) {
        var nextDifferences: [Double] = []
        var rowMaximum = 0.0
        var largest: (text: Int, position: Int, difference: Double)?
        for (index, sequence) in tokens.enumerated() where sequence.count >= 2 {
            session.reset()
            guard let own = try? session.logits(for: sequence, from: 0), let theirs = reference.logits(sequence) else {
                print("文 \(index) を評価できません")
                continue
            }
            let vocabulary = own.vocabularySize
            for position in 0..<sequence.count {
                let mine = own.logSoftmax(row: position)
                let normalizer = theirs.withUnsafeBufferPointer { Logits.logSumExp($0.baseAddress! + position * vocabulary, count: vocabulary) }
                for token in 0..<vocabulary {
                    rowMaximum = max(rowMaximum, abs(Double(mine[token]) - (Double(theirs[position * vocabulary + token]) - normalizer)))
                }
                if position + 1 < sequence.count {
                    let next = Int(sequence[position + 1])
                    let difference = abs(Double(mine[next]) - (Double(theirs[position * vocabulary + next]) - normalizer))
                    nextDifferences.append(difference)
                    if difference > (largest?.difference ?? -1) { largest = (index, position, difference) }
                }
            }
        }
        print(String(format: "次のトークンの対数確率の差: 最大 %.6f，中央値 %.6f，平均 %.6f(位置 %d)",
                     nextDifferences.max() ?? 0, median(nextDifferences),
                     nextDifferences.reduce(0, +) / Double(max(1, nextDifferences.count)), nextDifferences.count))
        let sorted = nextDifferences.sorted()
        let percentile99 = sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, sorted.count * 99 / 100)]
        let above = Double(sorted.filter { $0 > 0.01 }.count) / Double(max(1, sorted.count))
        print(String(format: "  99%% 点 %.6f，0.01 を超える位置の割合 %.4f", percentile99, above))
        print(String(format: "log softmax 全体の差の最大: %.6f", rowMaximum))
        if let largest { print("差の最も大きい所: 文 \(largest.text) の位置 \(largest.position)") }
    }
    #endif

    /// 速さ．ほかのプロセスが CPU を使っていても比べられるよう，経過時間ではなくこのプロセスの CPU 時間(clock)で測り，
    /// 自作と llama.cpp を 1 回ずつ交互に動かして，それぞれ最も短い回をとる(どちらも 1 スレッド)
    static func measureSpeed(session: InferenceSession, reference: AnyObject?, tokens: [[Int32]], rounds: Int) {
        let total = tokens.reduce(0) { $0 + $1.count }
        func seconds(_ body: () -> Void) -> Double {
            let start = clock()
            body()
            return Double(clock() - start) / Double(CLOCKS_PER_SEC)
        }
        for (label, allLogits) in [("すべての位置のロジット", true), ("最後の位置のロジットだけ", false)] {
            var ownBest = Double.infinity
            var theirBest = Double.infinity
            for _ in 0..<max(1, rounds) {
                ownBest = min(ownBest, seconds {
                    for sequence in tokens where !sequence.isEmpty {
                        session.reset()
                        _ = try? session.logits(for: sequence, from: allLogits ? 0 : sequence.count - 1)
                    }
                })
                #if canImport(llama)
                if let reference = reference as? LlamaReference {
                    theirBest = min(theirBest, seconds {
                        for sequence in tokens where !sequence.isEmpty { _ = reference.evaluate(sequence, allLogits: allLogits) }
                    })
                }
                #endif
            }
            var line = String(format: "速さ(%@): 自作 %.0f トークン/秒", label, Double(total) / ownBest)
            if theirBest.isFinite {
                line += String(format: "，llama.cpp %.0f トークン/秒，比 %.2f", Double(total) / theirBest, theirBest / ownBest)
            }
            print(line)
        }
    }
}

#if canImport(llama)
extension InferenceCheck {
    /// 仲裁役(NihongoKitScorer)と同じ採点: 候補ごとに log P(表記のトークン + 「</s>」 | プロンプト)．
    /// 自作(まとめて採点・1 本ずつ採点)と llama.cpp(候補ごとに系列を分けて 1 回で評価．Zenzai と同じ考え方)を比べる
    static func measureCandidates(model: LanguageModel, session: InferenceSession, reference: LlamaReference,
                                  cases: [(prompt: String, candidates: [String])], rounds: Int) {
        let endToken = model.tokenizer.token(of: Array("</s>".utf8)) ?? model.tokenizer.eosToken
        let inputs = cases.map { item in
            (model.tokenizer.tokenize(item.prompt, addSpecial: true, parseSpecial: false),
             item.candidates.map { model.tokenizer.tokenize($0, addSpecial: false, parseSpecial: false) + [endToken] })
        }
        var batched: [[Double]] = []
        var sequential: [[Double]] = []
        var theirs: [[Double]] = []
        var theirsSequential: [[Double]] = []
        for (prompt, candidates) in inputs {
            theirsSequential.append(candidates.map { candidate in
                let tokens = prompt + candidate
                guard let logits = reference.logits(tokens) else { return .nan }
                var total = 0.0
                for position in (prompt.count - 1)..<(tokens.count - 1) {
                    let row = logits.withUnsafeBufferPointer { $0.baseAddress! + position * reference.vocabularySize }
                    total += Double(row[Int(tokens[position + 1])]) - Logits.logSumExp(row, count: reference.vocabularySize)
                }
                return total
            })
            session.reset()
            batched.append(((try? session.continuationLogProbabilities(prefix: prompt, continuations: candidates)) ?? []).map { $0.reduce(0, +) })
            session.reset()
            sequential.append(candidates.map { candidate in
                ((try? session.tokenLogProbabilities(for: prompt + candidate, from: prompt.count - 1)) ?? []).reduce(0, +)
            })
            theirs.append(reference.scoreCandidates(prompt: prompt, candidates: candidates) ?? [])
        }
        let same = zip(batched, sequential).filter { $0.0.map(\.bitPattern) == $0.1.map(\.bitPattern) }.count
        // 1 本ずつの採点の最初の候補は，プロンプトと合わせて初めから評価する．64 個以上だと 64 個の区切りの注意の道を通るので，ずれうる
        let long = inputs.filter { $0.0.count + ($0.1.first?.count ?? 0) >= 64 }.count
        print("候補の採点(1 文に候補 5 個): まとめた採点と 1 本ずつの採点がビット単位で同じ文 \(same) / \(inputs.count)"
            + "(プロンプトと最初の候補で 64 トークン以上の文 \(long))")
        func report(_ label: String, _ x: [[Double]], _ y: [[Double]]) {
            var differences: [Double] = []
            for (a, b) in zip(x, y) where a.count == b.count {
                for (p, q) in zip(a, b) where p.isFinite && q.isFinite { differences.append(abs(p - q)) }
            }
            print(String(format: "候補の採点の差(候補ごとの和) %@: 最大 %.6f，中央値 %.6f(候補 %d)", label,
                         differences.max() ?? 0, median(differences), differences.count))
        }
        report("自作(まとめて) - llama.cpp(1 本ずつ)", batched, theirsSequential)
        report("自作(まとめて) - llama.cpp(まとめて)", batched, theirs)
        report("llama.cpp どうし(まとめて - 1 本ずつ)", theirs, theirsSequential)
        func seconds(_ body: () -> Void) -> Double {
            let start = clock()
            body()
            return Double(clock() - start) / Double(CLOCKS_PER_SEC)
        }
        var best = (batched: Double.infinity, sequential: Double.infinity, llama: Double.infinity)
        for _ in 0..<max(1, rounds) {
            best.batched = min(best.batched, seconds {
                for (prompt, candidates) in inputs {
                    session.reset()
                    _ = try? session.continuationLogProbabilities(prefix: prompt, continuations: candidates)
                }
            })
            best.sequential = min(best.sequential, seconds {
                for (prompt, candidates) in inputs {
                    session.reset()
                    for candidate in candidates { _ = try? session.tokenLogProbabilities(for: prompt + candidate, from: prompt.count - 1) }
                }
            })
            best.llama = min(best.llama, seconds {
                for (prompt, candidates) in inputs { _ = reference.scoreCandidates(prompt: prompt, candidates: candidates) }
            })
        }
        let count = Double(max(1, inputs.count))
        print(String(format: "候補の採点の速さ(1 文あたりの CPU 時間): 自作 まとめて %.2f ms，1 本ずつ %.2f ms，llama.cpp %.2f ms，比(llama.cpp / 自作のまとめて) %.2f",
                     best.batched / count * 1000, best.sequential / count * 1000, best.llama / count * 1000, best.llama / best.batched))
    }
}

/// llama.cpp で同じモデルを動かす(Zenzai の ZenzContext と同じ文脈の設定．スレッドは 1 つ)
final class LlamaReference {
    private let model: OpaquePointer
    private let vocab: OpaquePointer
    private let context: OpaquePointer
    private var batch: llama_batch
    let vocabularySize: Int

    /// - Parameter cpuVariant: llama.cpp の CPU の命令の版(haswell，sse42 など)．nil なら llama.cpp が CPU に合うものを選ぶ
    init(path: String, cpuVariant: String?) throws {
        // Linux の llama.cpp は CPU の命令ごとのライブラリを実行時に選んで読む．LD_LIBRARY_PATH の先頭の場所から探す
        let directory = ProcessInfo.processInfo.environment["LD_LIBRARY_PATH"]?.split(separator: ":").first.map(String.init)
        if let directory, let cpuVariant {
            // CPU の命令の版を決めて読む(llama.cpp どうしでも CPU の版で結果が違うのを見るため)
            _ = ggml_backend_load("\(directory)/libggml-cpu-\(cpuVariant).so")
        } else if let directory {
            ggml_backend_load_all_from_path(String(directory))
        } else {
            ggml_backend_load_all()
        }
        llama_backend_init()
        var modelParameters = llama_model_default_params()
        modelParameters.use_mmap = true
        modelParameters.n_gpu_layers = 0
        guard let model = llama_model_load_from_file(path, modelParameters), let vocab = llama_model_get_vocab(model) else {
            throw InferenceError.unreadable
        }
        var parameters = llama_context_default_params()
        parameters.n_ctx = 512
        parameters.n_seq_max = 34
        parameters.kv_unified = true
        parameters.flash_attn_type = LLAMA_FLASH_ATTN_TYPE_ENABLED
        parameters.n_threads = 1
        parameters.n_threads_batch = 1
        parameters.n_batch = 512
        parameters.n_ubatch = 64
        parameters.no_perf = true
        parameters.offload_kqv = false
        guard let context = llama_init_from_model(model, parameters) else { throw InferenceError.unreadable }
        self.model = model
        self.vocab = vocab
        self.context = context
        batch = llama_batch_init(512, 0, 1)
        vocabularySize = Int(llama_vocab_n_tokens(vocab))
    }

    deinit {
        llama_batch_free(batch)
        llama_free(context)
        llama_model_free(model)
    }

    /// Zenzai の tokenize と同じ呼び方(parse_special = false)
    func tokenize(_ text: String, addSpecial: Bool) -> [Int32] {
        let length = text.utf8.count
        let capacity = length + 2
        var tokens = [llama_token](repeating: 0, count: capacity)
        let count = tokens.withUnsafeMutableBufferPointer {
            llama_tokenize(vocab, text, Int32(length), $0.baseAddress, Int32(capacity), addSpecial, false)
        }
        return count < 0 ? [] : Array(tokens.prefix(Int(count)))
    }

    /// 並びを初めから評価する．allLogits なら全位置，そうでなければ最後の位置のロジットだけ求める
    @discardableResult
    func evaluate(_ tokens: [Int32], allLogits: Bool) -> Bool {
        llama_memory_clear(llama_get_memory(context), true)
        guard tokens.count <= 512 else { return false }
        batch.n_tokens = Int32(tokens.count)
        for (index, token) in tokens.enumerated() {
            batch.token[index] = token
            batch.pos[index] = Int32(index)
            batch.n_seq_id[index] = 1
            batch.seq_id[index]![0] = 0
            batch.logits[index] = allLogits || index == tokens.count - 1 ? 1 : 0
        }
        return llama_decode(context, batch) == 0
    }

    /// 候補ごとの log P(候補 | プロンプト)．プロンプトを系列 0 で評価し，候補ごとの系列(1 から)に写して，候補のトークンを 1 回でまとめて評価する
    func scoreCandidates(prompt: [Int32], candidates: [[Int32]]) -> [Double]? {
        let memory = llama_get_memory(context)
        llama_memory_clear(memory, true)
        guard !prompt.isEmpty, candidates.count < 33, prompt.count + candidates.reduce(0) { $0 + $1.count } <= 512 else { return nil }
        batch.n_tokens = Int32(prompt.count)
        for (index, token) in prompt.enumerated() {
            batch.token[index] = token
            batch.pos[index] = Int32(index)
            batch.n_seq_id[index] = 1
            batch.seq_id[index]![0] = 0
            batch.logits[index] = index == prompt.count - 1 ? 1 : 0
        }
        guard llama_decode(context, batch) == 0, let head = llama_get_logits_ith(context, Int32(prompt.count - 1)) else { return nil }
        let headNormalizer = Logits.logSumExp(head, count: vocabularySize)
        var totals = candidates.map { $0.first.map { Double(head[Int($0)]) - headNormalizer } ?? 0 }
        for sequence in 1...max(1, candidates.count) { llama_memory_seq_cp(memory, 0, Int32(sequence), -1, -1) }
        var index = 0
        var rows: [(candidate: Int, offset: Int)] = []
        for (candidate, tokens) in candidates.enumerated() {
            for (offset, token) in tokens.enumerated() {
                batch.token[index] = token
                batch.pos[index] = Int32(prompt.count + offset)
                batch.n_seq_id[index] = 1
                batch.seq_id[index]![0] = Int32(candidate + 1)
                batch.logits[index] = 1
                rows.append((candidate, offset))
                index += 1
            }
        }
        batch.n_tokens = Int32(index)
        guard index > 0, llama_decode(context, batch) == 0 else { return totals }
        for (row, item) in rows.enumerated() where item.offset + 1 < candidates[item.candidate].count {
            guard let logits = llama_get_logits_ith(context, Int32(row)) else { return nil }
            let next = Int(candidates[item.candidate][item.offset + 1])
            totals[item.candidate] += Double(logits[next]) - Logits.logSumExp(logits, count: vocabularySize)
        }
        return totals
    }

    /// 全位置のロジット(位置 × 語彙)
    func logits(_ tokens: [Int32]) -> [Float]? {
        guard evaluate(tokens, allLogits: true) else { return nil }
        var result = [Float](repeating: 0, count: tokens.count * vocabularySize)
        for position in 0..<tokens.count {
            guard let row = llama_get_logits_ith(context, Int32(position)) else { return nil }
            for token in 0..<vocabularySize { result[position * vocabularySize + token] = row[token] }
        }
        return result
    }
}
#endif
