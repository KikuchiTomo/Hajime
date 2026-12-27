import Foundation
import HajimeDomain

/// かな漢字変換のポート．入力欄ごとに 1 つ作る(変換の途中の状態を入力欄ごとに分けるため)．
///
/// 変換エンジン(AzooKeyKanaKanjiConverter)はスレッドセーフではないので，メインスレッドだけで呼ぶ．
/// Zenzai のような重い変換を入れるときは，ここを非同期にする ADR を書く．
/// 打ち間違いの訂正を，入力を処理するスレッドとは別に求める(R-02)．
/// 訂正は 1 文に 1 秒ほどかかることがあるので，打鍵を止めないよう別の変換器で求め，結果をあとから渡す
public protocol TypoCorrecting: Sendable {
    /// キーの並びごとの訂正の候補(よさそうな順)
    func corrections(forKeys keys: [String], leftContext: String?) async -> [String: [ReadingCorrection]]
    /// 打っているあいだに，同じ並びの訂正を前もって求めておく(打鍵が止まって見直すときに待たせないため)．
    /// 求めた結果は corrections と同じになる．取り消されたら途中でやめ，そこまでの分を次に使う
    func prefetch(forKeys keys: [String], leftContext: String?) async
    /// 末尾に打ちかけのローマ字(「…ましょうak」の k)が残る並びも，打ちかけとして読みの確率を求められるか．
    /// できるなら，打鍵が止まったときも末尾の打ちかけを含めて見直す(「ak」の入れ替えなど，末尾の打ち間違いを直す)
    var scoresPendingRomaji: Bool { get }
}

extension TypoCorrecting {
    public func prefetch(forKeys keys: [String], leftContext: String?) async {}
    public var scoresPendingRomaji: Bool { false }
}

@MainActor
public protocol KanaKanjiConverting: AnyObject {
    /// 読み全体の候補と，読みの先頭の一部だけの候補を，よさそうな順に返す
    func candidates(for reading: String) -> [Candidate]
    /// 読みの先頭の文節の候補だけを，よさそうな順に返す(文節格子に使う)
    func clauseCandidates(for reading: String) -> [Candidate]
    /// 変換の一覧(Space)に出す，読み全体の候補．candidates に，打っているあいだは出さない候補(コマンドなど)を足したもの
    func listCandidates(for reading: String) -> [Candidate]
    /// 読み全体を 1 つの表現(計算・郵便番号・日付・数と単位)として読むか．そのときは文節に分けない
    func readsAsWhole(_ reading: String) -> Bool
    /// 打っている読みに続く語の予測(入力中の候補)．読み全体を置き換える候補として返す
    func predictions(for reading: String) -> [Candidate]
    /// 文節の読みだけの候補(Zenzai を使わない．学習と辞書の語は使う)．分岐図の文節ごとの候補に使う．
    /// 文節の読みだけでは文脈が無いので Zenzai は役に立たず，ライブ変換と同じ変換の状態で求めると，その状態を捨てて遅くなる
    func segmentCandidates(for reading: String) -> [Candidate]
    /// 文脈を見ない辞書の変換の候補(Zenzai を使わない)．短い読みの語を文脈なしで並べるときに使う(文節の先頭の語の選び直しなど)
    func dictionaryCandidates(for reading: String) -> [Candidate]
    /// 読みの全体が，利用者が登録した語(ユーザー辞書・リンクした辞書)の読みと同じか
    func hasRegisteredWord(for reading: String) -> Bool
    /// 読みとしてのもっともらしさ(大きいほどよい)．候補を作らずに点数だけを求める軽い変換で計る．
    /// 英単語の見分けや打ち間違いの見直しで，読みどうしを比べるのに使う
    func plausibility(of reading: String) -> Double
    /// 打ち間違いを直すかの判定(ReadingCorrectionRule の dictionary)で，読みどうしを比べるときのもっともらしさ(大きいほどよい)．
    /// 既定は plausibility．表示する変換と同じ点(言語モデルの点を含む)で比べられるエンジンは，その点を返す
    func typoPlausibility(of reading: String) -> Double
    /// 読み全体を Zenzai を使わずに変換したときの語の並び．文節の区切りを決めるのに使う(ClauseSplitter)．
    /// Zenzai が書き換えた候補は語の区切りを持たないことがあるので，区切りはこちらで決める
    func segmentationWords(for reading: String) -> [Candidate.Word]
    /// 利用者が前に直した語を含む文の候補に，合議で足す点数を返すもの(直した変換の記録．R-33)．nil なら足さない．
    /// 点数は記録のデータだけで決まるので，速い PC でも遅い PC でも同じ答えになる
    func setPreference(_ provider: (@MainActor (_ candidate: Candidate, _ reading: String) -> Double)?)
    /// 表記を読みの語に切った並び(辞書で，その表記になる語の並びを引く)．Zenzai や別のモデルが出した文節は語の区切りと固有名詞の種類を持たないので，
    /// 直した変換の記録(R-33)で，直した語だけを取り出すのに使う．確定のときの 1 回だけ呼ぶ．作れなければ nil
    func alignedWords(of text: String, reading: String) -> [Candidate.Word]?
    /// alignedWords と同じく辞書で表記を読みにそろえたときの，その語の並びの点数(語の点とつなぎの点．大きいほどよい)．作れなければ nil．
    /// 古典エンジンが出していない表記(文節を差し替えた文など)を，古典の候補と同じ物差しで比べるのに使う(評価の道具)
    func alignedScore(of text: String, reading: String) -> Double?
    /// 文として自然かを，文字の並びの言語モデルで採点する(自然対数．大きいほどよい)．データが無ければ nil．
    /// 読み直しで，見えている文と，文節を別の表記に替えた文を比べるのに使う
    func sentenceScores(of texts: [String]) -> [Double]?
    /// segmentationWords の変換を，待たずに裏で求めておく．手元にあれば true．false なら裏で求めているので，true になるまで呼び直す．
    /// 裏で求められない変換器では true を返す(segmentationWords の中で求める)
    func prepareSegmentationWords(for reading: String) -> Bool
    /// 打ったキーの打ち間違いを直した読みの候補を，よさそうな順に返す(「ようですね」→「よいですね」)．
    /// 文脈を見る変換(Zenzai)が無ければ空．重いので 1 キーごとには呼ばない
    func typoCorrections(forKeys keys: String) -> [ReadingCorrection]
    /// キーの並びをそのまま読んだときの，文脈を見る言語モデル(Zenzai)の点数．並びごとに返し，使えなければ nil
    func languageModelScores(forKeys keys: [String]) -> [Double?]
    /// 入力位置の前にある文字列(左の文脈)を伝える．文脈を使えるエンジン(Zenzai)が変換の手がかりにする
    func setLeftContext(_ text: String?)
    /// 次の入力で渡される見込みの左の文脈を，AI モデルに前もって読ませる(確定した直後の空き時間に，裏で行う)．
    /// 最初の変換が文脈を読む時間を待たなくて済む．変換の結果は変わらない(モデルの途中の値を残すだけ)
    func warmUp(leftContext: String?)
    /// 前もって読ませる仕事が終わるまで待つ(評価の道具が，打つ前に済ませた状態を作るのに使う)
    func settleWarmUp()
    /// 候補を確定したことを伝える．学習に使う
    func didCommit(_ candidate: Candidate)
    /// 候補を確定したことを伝えるが，学ばせない(続く変換の文脈にはなる)．学ばせるものは learnPhrase で渡す
    func didCommitWithoutLearning(_ candidate: Candidate)
    /// 確定した入力の全体を，語ごとではなく 1 つの語句として学ばせる(文脈学習．R-33)．変換エンジンの学習は前後の語を見ないので，
    /// 短い語を 1 つずつ覚えると，別の文の同じ読みまで変わる．全体なら，同じ語句を打ったときの予測と変換にだけ効く
    /// 学ぶのは次の入力を始めたとき(settleLastPhrase)．確定してすぐ消した語句を学ばないため．入力欄を離れて学習を書き出すときにも学ぶ．
    /// 打ち間違いらしい所がある語句(PhraseTypoCheck)は，2 回目に確定したときに学ぶ
    /// - Parameters:
    ///   - candidates: 確定した候補(エンジンの候補だけ)を，文の中の順に
    ///   - chosen: 利用者が選び直した候補か．選び直したものは，打ち間違いらしくても 1 回で学ぶ
    func learnPhrase(_ candidates: [Candidate], chosen: Bool)
    /// learnPhrase で渡した最後の語句を学ぶか，やめるかを決める．渡していなければ何もしない
    /// - Parameter erased: 確定した文字を，すぐに消したか．消したら学ばない(前に学んだ分は残る)
    func settleLastPhrase(erased: Bool)
    /// 入力を最後まで確定した，または取り消した．学習を使わない変換(suspendLearningUntilEnd)もここで終える
    func endComposition()
    /// 候補を学習から消す(キー設定の表の「学習から消す」．R-17)
    func forget(_ candidate: Candidate)
    /// 候補のうち，読みの range(候補の読みの先頭からの文字数)に当たる語だけを学習から消す
    /// (文全体の候補を切り出した文節で，その文節の語だけを消す)
    func forget(_ candidate: Candidate, readingRange range: Range<Int>)
    /// 最後に終えた入力で確定した語の学習を取り消す．取り消すものがあれば true．
    /// 最後に確定した入力が学ばなかったとき(学習を使わない変換)は，その前の入力の学習は取り消さない
    func forgetLastCommit() -> Bool
    /// 最後に確定した入力の候補を，もう一度確定したり学習から消したりできるようにする(確定の取り消し)．
    /// 確定を取り消した入力は，その候補のまま変換を続ける．学習の取り消しは forgetLastCommit で行う
    func reopenLastCommit()
    /// 今の入力を終えるまで，学習を使わずに変換し，確定しても学ばない(キー設定の表の「学習を使わずに変換」)
    func suspendLearningUntilEnd()
    /// 取り込んだ辞書から引いた語を渡す(R-16)．エンジンは読みの中の語として使う．同じものが続くときは何もしなくてよい
    func setAuxiliaryWords(_ words: [AuxiliaryWord])
    /// 入力先のアプリ(バンドル ID)を伝える．アプリの条件の辞書を選ぶのに使う
    func setApplication(_ identifier: String?)
    /// 候補がどの取り込んだ辞書の語か(分岐図に小さく出す)．取り込んだ辞書の語でなければ nil
    func sourceName(of text: String, reading: String) -> String?
    /// 絵文字の候補(origin が .emoji)の日本語の名前(語の意味のカードに出す)．絵文字でなければ nil
    func emojiName(of text: String) -> String?
    /// 前後の文脈や検証木で並べ替えたあとの文節の候補から，新しい第 1 候補の語と名前が合わなくなった読みの絵文字を除く(R-26．
    /// 「かえる」だけなら第 1 候補は「カエル」で 🐸 を出すが，「家に帰る」の文節では第 1 候補が「帰る」になるので出さない)
    func keepingRelevantEmoji(_ candidates: [Candidate], reading: String) -> [Candidate]
    /// 打鍵が止まる前の入力中の表示(ライブ変換)を求めているあいだは true．文脈を見る変換(Zenzai)が 1 キーの時間に
    /// 収まらない環境(GPU の無い Windows など)では，そのあいだ Zenzai を使わずに求め，打鍵が止まったときや Space では使う
    func setTyping(_ typing: Bool)
    /// キーの処理を始めた(true)・終えた(false)．処理の中で変換を求めるとき，裏で動いている言語モデルの推論を待たず，途中でやめさせてよい
    func setUrgent(_ urgent: Bool)
    /// 打鍵の経路で，手元に無い変換を待たずに裏で求めるか．true のあいだ，まだ求めていない読みの candidates(for:) は空を返し，
    /// 裏で求め終えたら setArrivalObserver の処理を呼ぶ．変換を裏で求められない変換器では何もしない(今までどおり待って求める)
    func setDeferring(_ deferring: Bool)
    /// 前に呼んでから，待たずに裏へ回した変換があったか(返した候補が空でも「候補が無い」とは限らない)
    func consumeDeferredMiss() -> Bool
    /// 裏で求めていた変換が届いたときに呼ぶ処理を入れる
    func setArrivalObserver(_ observer: (@MainActor () -> Void)?)
    /// 打鍵が止まったあとの処理が使う変換(打鍵が止まったときの candidates(for:) と同じ問い)を，待たずに裏で求めておく．
    /// 手元にあれば true．false なら裏で求めているので，届くまで呼び直す(届く前に candidates(for:) を呼べば，その中で待つ)．
    /// 変換を裏で求められない変換器と，求められなかった読みでは true を返す(今までどおり candidates(for:) の中で求める)
    func prefetchCandidates(for reading: String) -> Bool
    /// body の中で要る変換が，すべて手元にあるか．無いものは裏で求め始めて false を返すので，少し待って呼び直す．
    /// true になってから同じ手順を行えば，変換を待たずに済む．無い変換は空として body を続けるので，body は状態を変えないものだけにする．
    /// 変換を裏で求められない変換器では，body を行わずに true を返す(今までどおり，本番の中で求める)
    func prepares(_ body: () -> Void) -> Bool
    /// 入力中の表示を Zenzai なしで求めたため，打鍵の合間に Zenzai で求めておく読みがあるか
    var hasDeferredConversion: Bool { get }
    /// 打鍵の合間に，Zenzai なしで済ませた読みを Zenzai で求めておく(打鍵が止まったときや Space ですぐ使えるように)
    func performDeferredConversion()
}

extension KanaKanjiConverting {
    public func typoPlausibility(of reading: String) -> Double { plausibility(of: reading) }
    public func warmUp(leftContext: String?) {}
    public func settleWarmUp() {}
    public func alignedWords(of text: String, reading: String) -> [Candidate.Word]? { nil }
    public func alignedScore(of text: String, reading: String) -> Double? { nil }
    public func setPreference(_ provider: (@MainActor (_ candidate: Candidate, _ reading: String) -> Double)?) {}
    public func didCommitWithoutLearning(_ candidate: Candidate) {}
    public func learnPhrase(_ candidates: [Candidate], chosen: Bool) {}
    public func settleLastPhrase(erased: Bool) {}
    public func setTyping(_ typing: Bool) {}
    public func setUrgent(_ urgent: Bool) {}
    public func setDeferring(_ deferring: Bool) {}
    public func consumeDeferredMiss() -> Bool { false }
    public func setArrivalObserver(_ observer: (@MainActor () -> Void)?) {}
    public func prefetchCandidates(for reading: String) -> Bool { true }
    public func prepares(_ body: () -> Void) -> Bool { true }
    public func prepareSegmentationWords(for reading: String) -> Bool { true }
    public func sentenceScores(of texts: [String]) -> [Double]? { nil }
    public func listCandidates(for reading: String) -> [Candidate] { candidates(for: reading) }
    public func readsAsWhole(_ reading: String) -> Bool { false }
    public var hasDeferredConversion: Bool { false }
    public func performDeferredConversion() {}
    public func predictions(for reading: String) -> [Candidate] { [] }
    public func dictionaryCandidates(for reading: String) -> [Candidate] { candidates(for: reading) }
    public func hasRegisteredWord(for reading: String) -> Bool { false }
    public func segmentCandidates(for reading: String) -> [Candidate] { candidates(for: reading) }
    public func setAuxiliaryWords(_ words: [AuxiliaryWord]) {}
    public func setApplication(_ identifier: String?) {}
    public func sourceName(of text: String, reading: String) -> String? { nil }
    public func emojiName(of text: String) -> String? { nil }
    public func keepingRelevantEmoji(_ candidates: [Candidate], reading: String) -> [Candidate] { candidates }
    public func forget(_ candidate: Candidate, readingRange range: Range<Int>) { forget(candidate) }
}

/// 読みと文脈のもとで，候補の表記を同じ基準で採点するポート(検証木．ADR 0016)．
/// どの方法で作った候補も，文脈を見る言語モデル(Zenzai)の対数確率 log P(表記 | 読み, 文脈) で比べる
@MainActor
public protocol CandidateScoring: AnyObject {
    /// 表記ごとの対数確率(大きいほどよい)．前の表記ほど優先して採点し，採点できなかった表記(上限を超えたもの，
    /// 言語モデルが使えないとき)は nil．
    /// - Parameters:
    ///   - reading: 表記に当たる読み
    ///   - before: 同じ入力の中で読みの前にある文字(文節を採点するときの前の文節)．KanaKanjiConverting.setLeftContext で渡した文脈のあとに続ける
    ///   - after: 同じ入力の中で読みの後ろにある文字(後ろの文節)
    func scores(of texts: [String], reading: String, before: String, after: String) -> [Double?]
    /// scores と同じ点数を，待たずに裏で求めておく．求め終えていれば(求められないときも) true．同じ問いで true になるまで呼び直す
    func prepareScores(of texts: [String], reading: String, before: String, after: String) -> Bool
    /// 前に scores で求めた点数(同じ問いのとき)．求めていなければ nil．推論はしない
    func cachedScores(of texts: [String], reading: String, before: String, after: String) -> [Double?]?
    /// 採点が遅い環境(GPU の無い Windows など)か．遅ければ，打鍵の合間に前もって求めた点数だけを使い，Space では採点を待たない
    var prefersPrecomputedScores: Bool { get }
}

extension CandidateScoring {
    public func prepareScores(of texts: [String], reading: String, before: String, after: String) -> Bool {
        _ = scores(of: texts, reading: reading, before: before, after: after)
        return true
    }
}

/// 別のモデルの変換を合わせる(合議．ADR 0016 の案 2)．読み全体の変換を別のモデルでも求め，読みにそろえてから，
/// KanaKanjiConverting.candidates(for:) の結果に重ねる(第 1 候補にするか，2 番目に置くか)．
/// 別のモデルの推論は打鍵の合間か Space で行い，打鍵のあいだは行わない
@MainActor
public protocol CandidateFusing: AnyObject {
    /// 合議に使うモデルがあるか．無ければ何も求めない
    var canFuse: Bool { get }
    /// 別のモデルを使わない設定でも，第 1 候補を選び直せるか(残りの点数を足して第 1 候補と並びを選ぶか，Zenzai を使わない変換の仲裁役)
    var selectsWithoutOtherModel: Bool { get }
    /// advanceFusion を，推論を待たずに進める．推論は裏で行い，終わっていなければ waiting を返す(次のキーを待たせないため)
    func continueFusion(for reading: String) -> FusionProgress
    /// 読みを別のモデルでも変換し，合わせる結果を求めておく．すでに求めていれば何もしない．
    /// これを呼んだあとの candidates(for:) に結果が重なる
    /// - Parameter keepingFirst: 求めた結果で第 1 候補を替えない(2 番目から後ろにだけ重ねる)．
    ///   打鍵が止まったときの表示を出したあとの Space で，見えている文を変えないために渡す
    func prepareFusion(for reading: String, keepingFirst: Bool)
    /// prepareFusion を 1 歩(推論 1 回など)だけ進める．打鍵の合間に少しずつ求めるため．結果を求め終えたら true
    func advanceFusion(for reading: String) -> Bool
    /// prepareFusion で求めた結果があるか(求めても重ねる候補が無かったときも true)．推論はしない
    func hasFusion(for reading: String) -> Bool
    /// 合議のあとの第 1 候補が決まったか．並びを求め終える前に決まることがあり，決まれば candidates(for:) の先頭に入る
    func hasDecidedFirst(for reading: String) -> Bool
    /// prepareFusion か advanceFusion で求めた結果の種類．求め終えていなければ nil．推論はしない
    func fusionOutcome(for reading: String) -> FusionOutcome?
    /// 求めた結果が，文全体の候補をいくつかまとめて並べたものであるときの，その並び(candidates(for:) の先頭にこの順で入っている)．
    /// 一覧に出すとき，この候補はこの順のまま動かさない．求め終えていないか，並べていなければ空．推論はしない
    func fusionRanking(for reading: String) -> [Candidate]
    /// 別のモデルの推論が遅い環境か．遅ければ，打鍵の合間に前もって求めた結果だけを使い，Space では待たない
    var prefersPrecomputedFusion: Bool { get }
}

/// 打鍵の合間に，推論を待たずに進める 1 歩の結果(InputSession.continueFusion と continueScoring)
public enum FusionProgress: Sendable, Equatable {
    /// 裏で推論している．少し待って呼び直す
    case waiting
    /// まだ続きがある．次のキーに譲ってから呼び直す
    case advanced
    /// 求め終えた(求めるものが無いときも)
    case finished
}

extension CandidateFusing {
    public var canFuse: Bool { true }
    public var selectsWithoutOtherModel: Bool { false }

    public func hasDecidedFirst(for reading: String) -> Bool { hasFusion(for: reading) }

    public func continueFusion(for reading: String) -> FusionProgress { advanceFusion(for: reading) ? .finished : .advanced }

    /// 求めた結果で第 1 候補を替えてよいとき
    public func prepareFusion(for reading: String) {
        prepareFusion(for: reading, keepingFirst: false)
    }

    public func fusionRanking(for reading: String) -> [Candidate] { [] }
}

/// 文の一覧と読みと左の文脈を渡すと，言語モデルの対数確率が返る口．合議で候補を選ぶ処理(CombinedSelectionJob)は，モデルをこの口だけで使う．
/// モデルの種類や数，呼び方(変換器を通すか，推論のライブラリを直接呼ぶか)を，選ぶ処理に手を入れずに替えられるようにするため
@MainActor
public protocol SentenceScoring: AnyObject {
    /// 候補をまとめて 1 回の推論で採点できるか．できないモデルには，呼ぶ側が 1 つずつ渡す(打鍵の合間に進める 1 歩を短くするため)
    var scoresTogether: Bool { get }

    /// 表記ごとの log P(表記, 出力の終わり | 読み, 左の文脈)．前の表記ほど優先して採点する．
    /// 採点できなかった表記(上限に入らなかった，モデルを使えないなど)は nil
    /// 推論を裏で始めただけで，まだ終わっていなければ nil を返す．同じ引数で呼び直すと，終わっていれば結果を返す
    func logProbabilities(of texts: [String], reading: String, leftContext: String) -> [Double?]?
}

/// エンジンに渡す，取り込んだ辞書の語．costOffset は語の点数に足す値(優先度)
public struct AuxiliaryWord: Sendable, Equatable, Hashable {
    public var word: DictionaryWord
    public var costOffset: Float

    public init(word: DictionaryWord, costOffset: Float) {
        self.word = word
        self.costOffset = costOffset
    }
}

/// 取り込んだ辞書を読みで引く(R-16)
@MainActor
public protocol DictionaryLookup: AnyObject {
    /// 読みがちょうど reading の語
    func words(reading: String, in dictionary: ImportedDictionary) -> [DictionaryWord]
}

/// 同梱の専門用語の辞書を読みで引く(R-29)
@MainActor
public protocol TermDictionaryLookup: AnyObject {
    /// 読みがちょうど reading の語(分野では絞らない)
    func words(reading: String) -> [TermWord]
}

/// 確定済みの文字の読み(再変換で使う)．OS の機能で求める(macOS は CFStringTokenizer，Windows は IFELanguage)
@MainActor
public protocol ReadingTranscribing: AnyObject {
    /// text のひらがなの読み．求められなければ nil
    func reading(of text: String) -> String?
}

/// 確定済みの文字の読みのひとつ
public struct SurfaceReading: Sendable, Equatable {
    /// ひらがなの読み．英数字と記号は半角の字と記号のまま入る(「3月」→ 3がつ)
    public var reading: String
    /// 文字を作る語の並び．文節に分けるのに使う
    public var words: [Candidate.Word]

    public init(reading: String, words: [Candidate.Word] = []) {
        self.reading = reading
        self.words = words
    }
}

/// 確定済みの文字の読みを，同梱の辞書から求める(再変換で，OS が読みを教えないとき)
@MainActor
public protocol SurfaceReadingLookup: AnyObject {
    /// text の読みを，もっともらしい順に返す．読めない字があれば空．preceding は text の前の文字(手がかりにする)
    func readings(of text: String, after preceding: String) -> [SurfaceReading]
}

/// 取り込んだ連想の辞書を語で引く(R-18)．辞書の中身(類語の辞書・利用者が作った辞書)は差し替えられる
@MainActor
public protocol AssociationLookup: AnyObject {
    /// word を含む意味のまとまり．辞書に書いた順(よく使う意味から)
    func groups(for word: String, in dictionary: AssociationDictionary) -> [AssociationGroup]
}

/// 英単語の辞書のポート(R-02)．中身は端末の中だけで調べる
@MainActor
public protocol EnglishLexicon: AnyObject {
    func isWord(_ text: String) -> Bool
    /// 綴りを誤った単語に近い単語を，よさそうな順に返す
    func suggestions(for text: String) -> [String]
    /// 小文字で打った単語の決まった書き方(「openai」→ OpenAI．R-24)．決まっていなければ nil(打ったとおりにする)
    func spelling(of word: String) -> String?
    /// 日本語の文の中で，物差しにする名詞(DefaultSettings.englishWordPlaceholder)の代わりに word が出る割合の対数．
    /// ローマ字として読めてしまう英単語を，日本語として読んだ文と比べるのに使う(R-02)
    func logRatio(of word: String) -> Double
    /// 物差しにする名詞(DefaultSettings.englishWordPlaceholder)の回数を，動作の名詞(englishActionPlaceholder)の回数で割った値の対数．
    /// 後ろに「する」の続く英単語では，動作の名詞と比べるので，logRatio にこれを足す
    var actionNounLogRatio: Double { get }
    /// 同梱のデータか英語の語の辞書にある語か．OS のスペルチェッカーだけが知っている語(「rumina」)は false．
    /// 日本語としても読める語を英単語とみなすかを，OS や入っている辞書によらず同じにする(R-02)
    func isListed(_ word: String) -> Bool
    /// word をローマ字として読むと，日本語の文で英字の word より多く使われる漢字かひらがなの語(kawasaki → 川崎，samurai → 侍)になるか(R-02)
    func isOftenerJapanese(_ word: String) -> Bool
    /// word をローマ字として読んだ読みが，日本語の書き方としてありえないか(「file」→ ふぃぇ，「hello」→ へっぉ．R-02)
    func hasImpossibleReading(_ word: String) -> Bool
    /// 同梱の英単語のデータで，word が初めて入る語彙の大きさ(SCOWL の size)．小さいほど英語の文でよく使う語．データに無い語は nil(R-02)
    func vocabularySize(of word: String) -> Int?
}

extension EnglishLexicon {
    public func spelling(of word: String) -> String? { nil }
    public func logRatio(of word: String) -> Double { DefaultSettings.uncountedEnglishWordLogRatio }
    public var actionNounLogRatio: Double { 0 }
    public func isListed(_ word: String) -> Bool { true }
    public func isOftenerJapanese(_ word: String) -> Bool { false }
    public func hasImpossibleReading(_ word: String) -> Bool { false }
    public func vocabularySize(of word: String) -> Int? { nil }
}

@MainActor
public protocol SettingsReading: AnyObject {
    var current: Settings { get }
}

@MainActor
public protocol SettingsStoring: SettingsReading {
    func update(_ change: (inout Settings) -> Void) throws
}

/// 利用者が戻した日本語の補正を覚え，次から同じ語句を直さないようにするポート(設定の「直さない語句」に入れる)．
/// わざとそう打った語句を，打つたびに戻す手間をなくすため
@MainActor
public protocol CorrectionRejectionRecording: AnyObject {
    /// phrase は打ったままの読みのうち，直された部分を含む文節．覚えたら true(すでに覚えていれば false)
    func recordRejected(phrase: String) -> Bool
    /// 同じ綴りの英単語と日本語の語(SEO と 瀬尾，Kawasaki と 川崎)のうち，利用者が選び直したほう．word は打った英字．次からそちらを先に出す
    func recordSpelling(of word: String, as language: WordLanguage)
}

/// 入力中の予測のウィンドウに出した語句を，次から予測に出さないようにするポート(設定の「予測に表示しない語句」に入れる)
@MainActor
public protocol PredictionHiding: AnyObject {
    /// 入れたら true(すでに入っている・入れられないときは false)
    func hide(_ text: String) -> Bool
}

/// 設定が変わったことを知らせるポート．エンジンや設定の画面を新しい設定に合わせるのに使う
@MainActor
public protocol SettingsObserving: AnyObject {
    func observe(_ handler: @escaping (Settings) -> Void)
}

/// 今の日時と，今日からずらした日を返すポート．日付の候補(DateExpressions)に使う
@MainActor
public protocol CalendarReading: AnyObject {
    func now() -> CalendarDate
    func day(offsetFromToday offset: Int) -> CalendarDate
}

/// 使い方の記録を受け取るポート．回数だけを数え，入力した文字列は渡さない
@MainActor
public protocol UsageRecording: AnyObject {
    func record(_ event: UsageEvent)
}

/// 記録した回数を読むポート(設定の画面で見せる)
@MainActor
public protocol UsageReading: AnyObject {
    var counts: UsageCounts { get }
    func reset()
}

/// 郵便番号から住所を引くポート(R-13)．データは端末の中にあり，通信しない
@MainActor
public protocol PostalCodeLooking: AnyObject {
    /// 7 桁の郵便番号の住所．無ければ空
    func addresses(for code: String) -> [String]
}

/// 語の意味と同音異義語の使い分けの辞書を渡すポート(R-08)．辞書は端末の中にあり，通信しない
@MainActor
public protocol UsageDictionaryProviding: AnyObject {
    /// 意味と使い分けの辞書．読めないか読み終わっていなければ nil(このリポジトリで書いた組だけを使う)．待たずに返す
    var usageDictionary: UsageDictionary? { get }
}

/// 同梱の英語の語の辞書を渡すポート(R-24)．辞書は端末の中にあり，通信しない
@MainActor
public protocol EnglishTermProviding: AnyObject {
    /// 同梱の英語の語の辞書．読めなければ nil(利用者が足した語だけを使う)
    var englishTerms: EnglishTermDictionary? { get }
}

/// 同梱の英単語のデータを渡すポート(R-24)．データは端末の中にあり，通信しない
@MainActor
public protocol EnglishWordProviding: AnyObject {
    /// 同梱の英単語のデータ．読めなければ nil(OS のスペルチェッカーだけを使う)
    var englishWords: EnglishWordList? { get }
}

/// 日本語の文の中に英単語が出る回数のデータを渡すポート(R-02)．データは端末の中にあり，通信しない
@MainActor
public protocol EnglishWordFrequencyProviding: AnyObject {
    /// 同梱の回数のデータ．読めなければ nil(どの語も同じ割合とみなす)
    var englishWordFrequencies: EnglishWordFrequencies? { get }
}

/// 読みから絵文字を引くポート(「なく」→ 😢)．データは端末の中にあり，通信しない
@MainActor
public protocol EmojiLooking: AnyObject {
    /// 読みと同じ読みの絵文字(前方一致では引かない)のうち，文節の語(word．第 1 候補の表記と名詞か)と名前の語が合うもの(EmojiRelevance)．
    /// よさそうな順に limit 個まで．OS が描けない絵文字は除き，肌の色を変えられる絵文字は選んである肌の色にする．無ければ空
    func emoji(for reading: String, word: EmojiWord, limit: Int) -> [String]
    /// 絵文字の日本語の名前(CLDR の短い名前．😄 なら「笑顔」)．知らない絵文字なら nil
    func name(of emoji: String) -> String?
    /// 変換で絵文字を確定した．この読みで選んだことを覚えて，次から先に出す
    func didCommit(_ emoji: String, reading: String)
}

/// パレットで選んだ文字の使い方(PaletteUsage)を読み書きするポート．端末の中にだけ保存し，同期しない
@MainActor
public protocol PaletteUsageStoring: AnyObject {
    var usage: PaletteUsage { get }
    /// 使い方を変えて保存する．保存に失敗しても，変えた使い方はこのプロセスの中では使い続ける
    func update(_ change: (inout PaletteUsage) -> Void)
}

/// 直した変換の記録(CorrectionLedger．文脈学習．R-33)を読み書きするポート．端末の中にだけ保存し，同期しない．
/// 設定の「学習」が無効なら読まず，読むだけなら書かない
@MainActor
public protocol CorrectionLedgerStoring: AnyObject {
    /// 今の記録．学習が無効なら空
    var ledger: CorrectionLedger { get }
    /// 記録を変える．ファイルには flush で書く．学習が有効でなければ何もしない
    func update(_ change: (inout CorrectionLedger) -> Void)
    /// 変えた記録をファイルに書き出す．入力欄からフォーカスが外れたときなどに呼ぶ
    func flush()
    /// 記録をすべて消す(「学習した内容を消去」)．学習の設定によらず消す
    func removeAll()
    /// 合う行を消し，すぐにファイルへ書く(設定の画面の一覧から消したとき)．学習の設定によらず消す
    func remove(where matches: (CorrectionRecord) -> Bool)
    /// 文脈学習が初めて効いたときの案内を，もう出したか．端末ごとに 1 回だけ出す．記録を消しても戻さない
    var learningNoticeShown: Bool { get }
    /// 案内を出したことを覚える(読むだけの設定でも覚える．印のファイルだけを書き，打った内容は書かない)
    func markLearningNoticeShown()
    /// 設定の変更の提案(CorrectionStyleProposal)を，もう出したか．提案の種類ごとに端末で 1 回だけ出す
    func proposalShown(_ proposal: CorrectionStyleProposal) -> Bool
    /// 提案を出したことを覚える(印のファイルだけを書く)
    func markProposalShown(_ proposal: CorrectionStyleProposal)
}

/// 変換器が学習した語句を一覧で読み，1 つずつ消すポート
@MainActor
public protocol LearnedPhraseStoring: AnyObject {
    func learnedPhrases() -> [LearnedEntry]
    /// 学習の設定によらず消す
    func forget(_ phrases: [LearnedEntry])
}

/// 手書きの線から文字を探すポート(R-14)．端末の中だけで認識し，通信しない
public protocol HandwritingRecognizing: Sendable {
    /// 線(点の並び．左上が原点)を認識して，よさそうな順に文字列を返す
    func recognize(strokes: [[Point]], canvasSize: Size) async -> [String]
}

/// 同期のファイルの置き場所(R-15)．最初の実装は利用者が選んだフォルダ(FolderSyncBackend)．
/// Google Drive・Dropbox の API で読み書きする実装も，この形で足せるようにする(今は通信しない)
public protocol SyncBackend: Sendable {
    /// 同期のファイルの中身
    func read() throws -> SyncFiles
    /// 中身のあるファイルだけを書く
    func write(_ files: SyncFiles) throws
}

/// 同期のファイルの中身．読むときの nil はまだ無いこと，書くときの nil は書き直さないこと
public struct SyncFiles: Sendable, Equatable {
    public var current: Data?
    /// 0.4.4 までのバージョンが読み書きするファイル(LegacySync)
    public var legacy: Data?

    public init(current: Data? = nil, legacy: Data? = nil) {
        self.current = current
        self.legacy = legacy
    }

    public var isEmpty: Bool { current == nil && legacy == nil }
}

/// この Mac の同期の設定(フォルダ・範囲・記録)の保存先
@MainActor
public protocol SyncStateStoring: AnyObject {
    var state: SyncState { get }
    func save(_ state: SyncState) throws
}

/// この Mac の同期の設定．同期のファイルには入れない
public struct SyncState: Sendable, Equatable, Codable {
    public var isEnabled = false
    /// 選んだフォルダ(macOS のセキュリティスコープ付きのブックマーク)．フォルダを選んでいなければ nil
    public var folderBookmark: Data?
    /// 選んだフォルダのパス(Windows．ブックマークが無いため)．フォルダを選んでいなければ nil
    public var folderPath: String?
    /// 画面に出すフォルダの名前
    public var folderName: String?
    /// まとまりごとの範囲．無いまとまりは既定の範囲(SyncGroup.defaultScope)
    public var scopes: [SyncGroup: SyncScope] = [:]
    /// まとまりを同期していても，この Mac だけで持つ項目(Settings の CodingKeys の名前)
    public var localFields: Set<String> = []
    public var ledger = SyncLedger()

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case isEnabled, folderBookmark, folderPath, folderName, scopes, localFields, ledger
    }

    /// 項目を足しても前のバージョンで書いたファイルを読めるよう，無い項目は既定のままにする(読めないとフォルダの選択まで失うため)
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        folderBookmark = try container.decodeIfPresent(Data.self, forKey: .folderBookmark)
        folderPath = try container.decodeIfPresent(String.self, forKey: .folderPath)
        folderName = try container.decodeIfPresent(String.self, forKey: .folderName)
        scopes = try container.decodeIfPresent([SyncGroup: SyncScope].self, forKey: .scopes) ?? [:]
        localFields = try container.decodeIfPresent(Set<String>.self, forKey: .localFields) ?? []
        ledger = try container.decodeIfPresent(SyncLedger.self, forKey: .ledger) ?? SyncLedger()
    }

    public func scope(of group: SyncGroup) -> SyncScope { scopes[group] ?? group.defaultScope }
}

/// 同期の今の様子(設定の画面に出す)
public struct SyncStatus: Sendable, Equatable {
    public var state: SyncState
    /// 最後の同期で起きた問題．うまくいけば nil
    public var problem: SyncProblem?
    /// 同期している最中(取り込んだ辞書の索引を運んでいるあいだを含む)
    public var isSyncing: Bool

    public init(state: SyncState, problem: SyncProblem?, isSyncing: Bool) {
        self.state = state
        self.problem = problem
        self.isSyncing = isSyncing
    }
}

public enum SyncProblem: Sendable, Equatable {
    /// 読み書きできなかった
    case failed
    /// 同期のファイルが壊れている(上書きせずに止めた)
    case unreadable
    /// 選んだフォルダが無い・開けない
    case folderUnavailable
}

/// 同期の操作．設定の画面が別のプロセスにある Windows で，エンジンから同期を動かすのに使う
@MainActor
public protocol SyncControlling: AnyObject {
    var status: SyncStatus { get }
    /// フォルダのパスを選んで同期を始める．使えないパスなら SettingsFileFailure.invalidPath
    func chooseFolder(path: String) throws
    func setEnabled(_ enabled: Bool) throws
    func setScope(_ scope: SyncScope, for group: SyncGroup) throws
    /// 項目をこの PC だけで持つか(まとまりを同期していても)
    func setLocal(_ isLocal: Bool, field: String) throws
    func syncNow()
}

/// 設定の画面から頼まれたファイルの読み書きに失敗した理由
public enum SettingsFileFailure: Error, Sendable, Equatable {
    /// ローカルのドライブの絶対パスでない
    case invalidPath
    case notFound
    case tooLarge
    /// 中身を読めない(文字コード・形式)
    case unreadable
    /// 読める語や行が 1 つも無い
    case empty
    /// 設定のファイルではない
    case notSettings
    /// 取り込んだ辞書の数が上限に達している
    case tooMany
    /// 取り込み直す・消す辞書が一覧に無い
    case unknownDictionary
    case writeFailed
    /// 追加の語彙の配布物ではない(別の版か，壊れている)
    case notVocabulary
}

/// 追加の語彙(利用者が設定の画面から追加する大きい辞書)の操作．変えた結果は，次に起動したときから変換に使う
@MainActor
public protocol ExtraVocabularyManaging: AnyObject {
    var status: ExtraVocabularyStatus { get }
    /// 利用者が選んだ配布物のファイルを確かめて入れる．確かめに合わなければ何も変えない．通信はしない
    func install(from path: String) async throws(SettingsFileFailure)
    /// 次に起動したときに消す
    func remove() throws(SettingsFileFailure)
}

/// 設定に関わるファイルの読み書き(辞書の取り込み・バックアップ・除外設定の CSV・決まりの一覧)．
/// パスは設定の画面で利用者が選んだもの．重い読み書きはメインスレッドの外で行う
@MainActor
public protocol SettingsFileHandling: AnyObject {
    /// 辞書のファイルを取り込む．replacing を渡すと，その辞書を取り込み直す(名前と条件はそのまま)
    func importDictionary(from path: String, replacing id: String?) async throws(SettingsFileFailure) -> ImportedDictionary
    /// 辞書を一覧と索引から消す
    func removeDictionary(id: String) throws(SettingsFileFailure)
    /// 連想の辞書のファイルを取り込む(R-18)．replacing を渡すと，その辞書を取り込み直す(名前はそのまま)
    func importAssociationDictionary(from path: String, replacing id: String?) async throws(SettingsFileFailure) -> AssociationDictionary
    /// 連想の辞書を一覧と索引から消す．同梱の辞書は消せない
    func removeAssociationDictionary(id: String) throws(SettingsFileFailure)
    /// 取り込む前に，ファイルの中身の読み方(列が何として読まれたか，行ごとに取り込めるか)を返す．何も登録しない
    func previewImport(_ kind: ImportPreview.Kind, from path: String) async throws(SettingsFileFailure) -> ImportPreview
    /// ユーザー辞書を「読み<タブ>語」の行のファイルから取り込む．新しく足した語と，読めなかった行の数を返す
    func importUserDictionary(from path: String) async throws(SettingsFileFailure) -> (added: Int, skipped: Int)
    func exportUserDictionary(to path: String) async throws(SettingsFileFailure)
    /// すべての設定を JSON のファイルに書き出す
    func exportSettings(to path: String) async throws(SettingsFileFailure)
    /// 読み込んだ設定ですべてを置き換える
    func importSettings(from path: String) async throws(SettingsFileFailure)
    /// 除外設定の CSV を読み込む．足した規則と読めなかった行の数を返す
    func importProfileRules(from path: String) async throws(SettingsFileFailure) -> (added: Int, skipped: Int)
    func exportProfileRules(to path: String) async throws(SettingsFileFailure)
    /// 決まりの一覧を読み込む．足した(上書きを含む)行と，足せなかった行の数と，その理由(無ければ空)を返す．
    /// ローマ字の表は配列の表のファイルとして読み，形式はファイルの中身から見分ける
    func importRuleList(_ list: RuleList, from path: String) async throws(SettingsFileFailure) -> (added: Int, skipped: Int, note: String)
    func exportRuleList(_ list: RuleList, to path: String) async throws(SettingsFileFailure)
    /// キー設定の表のファイルを読む．表は変えない(置き換える前に，設定の画面で検査の結果を見せて確かめるため)．
    /// 形式はファイルの中身から見分け，取り込めなかった行はその行と理由を返す
    func readKeymapFile(from path: String) async throws(SettingsFileFailure) -> KeymapFile
    /// 今のキー設定の表をファイルに書き出す
    func exportKeymap(to path: String) async throws(SettingsFileFailure)
}

/// 起動のときに同梱のモデルと辞書を確かめた結果の記録を読み書きするポート(ADR 0017)．
/// 読めないときは nil を返し，呼ぶ側はすべて確かめ直す．書けなくても起動は続ける
public protocol VerificationRecordStoring: Sendable {
    func load() -> VerificationRecord?
    func save(_ record: VerificationRecord)
}

/// リンクした辞書(LinkedDictionary)の単語を返すポート．変換器がユーザー辞書の単語と合わせて使う
@MainActor
public protocol LinkedDictionaryReading: AnyObject {
    /// 有効な辞書の単語を，一覧の順に並べたもの
    var entries: [UserDictionaryEntry] { get }
}

/// リンクした辞書の一覧を保存するポート．パスは端末ごとに違うので，同期する設定とは別に保存する
@MainActor
public protocol LinkedDictionaryListStoring: AnyObject {
    /// 保存した一覧．無い・読めないときは空
    func load() -> [LinkedDictionary]
    func save(_ list: [LinkedDictionary]) throws
}

/// リンクした辞書のファイルから読んだ内容
public struct LinkedDictionaryContent: Sendable, Equatable {
    public var entries: [UserDictionaryEntry]
    /// 形式の誤りで読み飛ばした行の数
    public var skippedLineCount: Int

    public init(entries: [UserDictionaryEntry], skippedLineCount: Int = 0) {
        self.entries = entries
        self.skippedLineCount = skippedLineCount
    }
}

/// リンクした辞書のファイルを読むポート．ファイルは読むだけで，書き換えない．
///
/// つながらないネットワークドライブや，クラウドのフォルダで手元に無いファイルでは，返るまで時間がかかる．
/// LinkedDictionaries がメインスレッドの外から呼び，時間の上限で待つのをやめるので，実装は呼ばれたスレッドでそのまま読んでよい
public protocol LinkedDictionaryFileReading: Sendable {
    /// 更新を見分ける値(更新時刻とサイズ)．ファイルが無い・パスが使えないときは nil
    func stamp(ofPath path: String) async -> LinkedDictionaryFileStamp?
    /// ユーザー辞書のインポートと同じ形式で読む
    func read(path: String) async throws(LinkedDictionaryFailure) -> LinkedDictionaryContent
}
