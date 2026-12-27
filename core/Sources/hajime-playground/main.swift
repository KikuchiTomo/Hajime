import Foundation
import HajimeDomain
import HajimeConverter
import HajimeEngine

// 入力メソッドとして入れずに，ターミナルで変換を試し，精度を測る道具(make try)．composition root のひとつ．
//
// 使い方:
//   hajime-playground [--zenzai <モデル>]                         ローマ字を打って結果を見る
//   hajime-playground --write-surface-index <辞書のディレクトリ>   再変換に使う表記の索引(SurfaceIndex)を作り，辞書のディレクトリに書く(tools/dictionary/add_reading_index.sh)
//   hajime-playground --train-connection <zenz の形の JSONL> --converter-dictionary <HJCD> --output <書く場所> [--limit 組の数] [--rate 幅] [--epochs 回数] [--exclude TSV]...
//                                        自作のエンジンの辞書の接続のコストを，読みと表記の組から学び直す(ConnectionTraining)
//   hajime-playground --write-converter-surface-index <HJCD> --output <書く場所>   自作のエンジンの辞書から再変換の表記の索引を作る
//   hajime-playground --write-converter-reading-index <HJCD> --output <書く場所>   自作のエンジンの辞書から予測の読みの索引を作る
//   hajime-playground --write-reading-index <辞書のディレクトリ>   予測に使う読みの索引(ReadingIndex)を作り，辞書のディレクトリに書く(tools/dictionary/add_reading_index.sh が使う)
//   hajime-playground --pack-dictionary <辞書のディレクトリ> [--output <ファイル>] 辞書の本文(louds/・cb/・p/)を 1 つのファイルにまとめる(tools/dictionary/pack.sh が使う)
//   hajime-playground --evaluate <TSV> [--zenzai <モデル>]        評価用の文の正解の割合と変換の時間
//   hajime-playground --dump-part-of-speech   辞書 0.6.2(azooKey の辞書の品詞の番号)の品詞の表を，辞書に入れる文字の形で書き出す
//   hajime-playground --evaluate-converter <TSV> --converter-dictionary <HJCD> [--summary]   自作のかな漢字変換のエンジン(HajimeConverter)で同じように測る(azooKey の変換器は使わない)
//   hajime-playground --dump-candidates <TSV> [--zenzai <モデル>] [--score]
//   hajime-playground --score-texts <JSONL> --zenzai <モデル>   1 行 1 つの JSON(reading・context・candidates の text)の表記ごとの log P を JSON Lines で出す(別に求めた値と照らし合わせるため)
//   hajime-playground --dump-partials <TSV> [--count <数>] [--cuts <数>] [--low 0.3] [--high 0.9] [--short-share <割合>]
//                                                                正解を語に切り，語の切れ目で切った途中までの読みの候補と正解の前半を JSON Lines に出す(打ちかけの読みの学習と評価用)
//   hajime-playground --dump-arbiter <TSV> --nihongokit <モデル>   仲裁役で比べた候補(表記・そろえた古典の点・モデルの点)と，作った文と，1 行の時間を JSON Lines で出す
//                                                                (モデルを学習した側が，仲裁役の値を開発用の文で選ぶため)．組は TSV のファイル名，id は読めた行の 0 始まり
//   hajime-playground --dump-ranked <TSV> [--count <数>]   読み全体の候補を，語の区切り([表記, 読みの字数])とエンジンの点数つきで JSON Lines に出す(選び直しのモデルの学習用)
//                                                                文ごとの候補(上位 20)と時間を JSON Lines で出す(tools/evaluation/complementarity.py が読む)．
//                                                                --score を付けると，Zenzai を使わない変換の候補も合わせて検証木で採点した点数も出す
//   hajime-playground --bench-scoring <TSV> --zenzai <モデル> [--repeat 5] 検証木の採点 1 回の時間(文ごとに繰り返した最小と中央値)
//   hajime-playground --bench-jinen <TSV> --zenzai <モデル> --jinen <Jinen モデル> [--jinen-variant xsmall] jinen だけで 1 文を変換した時間と正解の数
//   hajime-playground --evaluate-selection <TSV> --zenzai <モデル> --jinen <Jinen モデル> --ngram <言語モデル> --search-table <探索のデータ> …
//                                                                合議で点数を足して選ぶときの，候補ごとの点数と時間(JSON Lines)
//   hajime-playground --evaluate-typing <TSV> [--space] [--interval <ミリ秒>] [--pause <ミリ秒>] [--real-time] [--candidates <数>]
//                                                                読みをローマ字で 1 キーずつ打ち(「ん」は nn)，アプリと同じ段取りでライブ変換を進め，
//                                                                打ち終えて --pause(既定 1000)止まったあと，Space を押さずに Enter で確定した文の正解の割合と，
//                                                                打っているあいだに前に出ていた漢字やカタカナを書き換えた回数を出す．
//                                                                --space を付けると，Enter の代わりに Space を 1 回押し，第 1 候補が押す前の表示と同じか，
//                                                                期待する文が文全体の一覧の何番目か，文節ごとの期待する表記が候補の何番目かを出す．
//                                                                既定では処理を待つだけで進め，--real-time で --interval(既定 100)ごとに実際に打つ
//                                                                (待つ上限は --quiet-limit <ミリ秒>．既定は 600000．2026-12-22 までは 100 で，混んだ機械では結果が回ごとに変わった)
//                                                                --dump-list <数> [--dump-parts list,segments] を付けると，Space を押したときの文全体の一覧と文節ごとの候補に並ぶ字を JSON Lines で書き出す．
//                                                                --exact-words off|whole|segment は，読みを確かめた語を候補の上に集める処理を止めるか，片方だけにする
//   hajime-playground --prediction-flow <TSV> [--live on|off] [--display always|whenLiveConversionOff]
//                                                                入力中の予測を Tab で確定する操作の流れ(アプリと同じ入力セッション)．TSV は ローマ字・期待する確定の文字
//   hajime-playground --check-examples <TSV>                      公式サイトなどに載せる例を流し，載せたとおりに出るかを確かめる(ExampleFlow)．TSV は 打つもの・期待する文字・設定(任意)
//   hajime-playground --layout-flow <配列> --sentences <ファイル>
//                                                                同梱の親指シフト系の配列(asuka tron shinGeta shinJIS)で，ひらがなの文を打つキーの列を作り，入力セッションに流して，出るかなが文と同じかを確かめる
//   hajime-playground --suggestion-flow <ファイル> [--live on|off]
//                                                                入力中の候補のウィンドウの操作の流れ(アプリと同じ入力セッション)．ファイルは 1 行が 1 つの筋書きで，
//                                                                空白で区切った語を 1 打ずつ流す(<tab> <down> <up> <enter> <esc> <space> <bs> のほかは 1 文字ずつ打つ)
//   hajime-playground --dump-predictions <TSV> [--index off] [--min-prefix <数>] [--index-count <数>] [--lookback <数>] [--limit <語の数>] [--shard-step <n> [--shard-offset <k>]] [--dictionary <ディレクトリ>]
//                                                                入力中の予測を，文の中の語を前から打っていったときの打鍵ごとに，求め方つきで JSON Lines に出す．TSV は 文の番号・語の前の読み・語の読み・語の表記
//   hajime-playground --evaluate-live <TSV> [--zenzai <モデル>]   打っている途中の表示の誤り
//   hajime-playground --evaluate-operations <TSV> [--presentation automatic,segmentList,list] [--shard k/n] [--warm-before-space] [--zenzai <モデル>]
//                                                                期待する文に着くまでの操作(↓ ← → ⇧← ⇧→)の数と，着いた割合．
//                                                                --no-reranking を付けると候補を検証木の点数で並べ替えない(設定の candidateReranking を切る)
//   (環境変数 HAJIME_SHOW_RECORDS があれば，直したあとの記録の行を標準エラーに出す)
//   hajime-playground --evaluate-learning <TSV> [--learning none|current|context|contextAlone] [--no-flush] [--zenzai <モデル>] [--jinen <Jinen モデル>]
//                                                                直して確定したあとの変換(学習の効き目と巻き添え)．TSV は 組の番号・役割(teach・same・other)・
//                                                                読み・正解の表記・見る部分(任意)・語の位置(任意)．組ごとに学習を消し，teach の文を直して確定してから
//                                                                組の文をもう一度変換する．--learning none は確定を飛ばす(学習なしの値)．current は変換エンジンの学習だけ，context は文脈学習も使う，contextAlone は文脈学習だけ．
//                                                                --no-flush は確定のあと学習データをファイルに書き出さない
//   hajime-playground --evaluate-learning-typos <TSV> [--commits <数>]   打ち間違えたまま確定した文と，覚えてほしい文が，そのあとの予測と変換に出るか
//   hajime-playground --evaluate-learning-sequence <TSV> [--learning none|current|context|contextAlone] [--zenzai <モデル>] [--jinen <Jinen モデル>]
//                                                                文を上から順に打ち，直して確定していく利用者のまね．Space の直後の文が期待する文と同じだった数．
//                                                                TSV は --evaluate と同じ
//   hajime-playground --evaluate-rereading <TSV> [--zenzai <モデル>] [--jinen <Jinen モデル>] [--ngram <言語モデル>] [--limit <数>]
//                                                [--readers classic,otherModel] [--score-margins off,0,1,2,3,4,6,inf] [--fusion-margins off,0,1,2,3,4,inf]
//                                                                打鍵が止まったあとの読み直し．見えている文を，Zenzai を使わない変換と合議の相手のモデルの文と
//                                                                文節ごとに比べ，チップが出る割合(過剰表示率)とチップで直せる割合(救済率)を，しきい値の組ごとに出す．
//                                                                S は検証木の点数の差，F は合議の点数の差のしきい値(off は見せない，inf は絞らない)
//                                                --dump で，絞る前の割れと点数を文ごとに JSON の 1 行で出す(変換をやり直さずにしきい値を調べるため)
//                                                --middle で，正しく変換できる文を真ん中の文節の前で切って測る(文の途中で手が止まったとき)
//                                                --interval <ミリ秒> でキーの間隔，--end enter|space|punctuation|leave で確定のしかたを決める
//   hajime-playground --jinen-memory <TSV> [--limit <数>] [--rounds <回数>] [--zenzai <モデル>] [--jinen <Jinen モデル>]
//                                                                jinen の常駐メモリーと，手放して読み直す時間と結果の同じさ(Linux の常駐メモリーだけ)
//   hajime-playground --rereading-flow <ファイル> [--suffix <キー>] [--summary] [--zenzai <モデル>] [--jinen <Jinen モデル>]
//                                                                読み直しの操作の流れ(RereadingFlow)．見えている文と確定した文が違う文を数える
//   hajime-playground --evaluate-typo <TSV> [--zenzai <モデル>] [--typing-interval <秒>]
//                                                                打ち間違いの補正(直した・示した・直さなかった)．
//                                                                --converter-dictionary と --nihongokit を付けると，自作のエンジンと自作の訂正(NihongoKitTypoService)で測る．
//                                                                --no-typo-service で訂正を別に求めない．--azookey-typo-service で自作のエンジンでも azooKey の fork の訂正を使う
//                                                                --typing-interval を付けると，その間隔で打ったときのように打鍵の合間に訂正を前もって求める
//   hajime-playground --evaluate-language <TSV> [--input-style romaji] [--as-app] [--review-at-pause] [--zenzai <モデル>]
//                                                                英字入力(自動)で英語と日本語を見分けた結果．
//                                                                --input-style romaji でローマ字入力，--as-app で英語の語の辞書(R-24)なども通す．
//                                                                打ったキーの「…」は打鍵が止まったとき，「‥」は打ち間違いの見直しまで進める．
//                                                                「⎋」は Esc，「⌫」は Backspace，「⇥」は Tab，「↓」は ↓，「⏎」は途中の Enter
//                                                                (--review-at-pause で「…」も見直しまで)．4 列目に種別を書くと種別ごとの正解の数も出す
//   hajime-playground --language-key-times <TSV> [--line <行>] [--idle] [--settle] [--zenzai <モデル>] 英字入力(自動)で 1 行を 1 キーずつ打った時間．
//                                                                --idle でキーごとに打鍵の合間の処理，--settle で打鍵が止まったときの処理の時間も出す(打った文字は出さない)
//   hajime-playground --evaluate-nasal <TSV> [--no-suggestions] [--zenzai <モデル>]
//                                                                「nn」のあとの母音を な行のつもりで打った入力に，補正の提案(「もしかして」と Space の候補)が
//                                                                出た割合・正しい割合・候補の順位と，打ったとおりが正しい行に余計に出た割合．
//                                                                --no-suggestions で「もしかして」を出さない設定にする
//   hajime-playground --single-nasal-adoptions <TSV>             1 つだけの n を「ん」に読み替えて 1 番目の読みにするか(キー<TAB>期待する文)．読みを採用した行だけを出し，数を数える(打った文字は出さない)
//   hajime-playground --nasal-gains <キー,キー,…>                な行に読み替えた読みと，変換のもっともらしさの差
//   hajime-playground --typo-candidates <キー> [--zenzai <モデル>] 打ったキーの訂正の候補と点数
//   hajime-playground --correction-features <TSV> [--zenzai <モデル>] 訂正の候補ごとの材料(重みと境目を決めるため)
//   hajime-playground --split <読み,読み,…>                      文節を区切るときに区切れる位置
//   hajime-playground --plausibility <読み,読み,…>               読みの変換のもっともらしさと時間
//   hajime-playground --reconversions <表記・正しい読み・前の文字の TSV> --dictionary <辞書> [--readings-only] [--show]   再変換の読みの正答率と，元の文字が 1 番目に出て Enter と Esc で戻るか(ReconversionEvaluation)
//   hajime-playground --panels <読み,読み,…> [--zenzai <モデル>] 読みを打ったときに候補のウィンドウ(入力中の候補のウィンドウ・分岐図・文節ごとの一覧・文全体の一覧)に出る候補．
//                                                                絵文字に印を付け，1 ページに見える数で区切る．--no-reranking で検証木の並べ替えを，
//                                                                --no-context で文節の候補の前後の文脈での並べ替えを切る
//   hajime-playground --words <読み,読み,…>                      読みを変換したときの語の並び
//   hajime-playground --english-terms <ファイル>                  英語の語の辞書(R-24)の語ごとの読み・語の並び・もっともらしさ・候補の先頭
//   hajime-playground --startup <同梱の辞書> [--zenzai <モデル>] [--zenzai-fast <xsmall のモデル>] [--jinen <small>] [--jinen-fast <xsmall>]
//                                                                [--language-model <同梱の言語モデル>] [--search-tables <探索のデータの組のディレクトリ>] [--verification-record <ファイル>]
//                                                                起動(モデルと辞書の確認・エンジン・warmUp)から最初の変換までの時間
//   hajime-playground --inference-check <GGUF> <文のファイル(1 行 1 文か，読み<TAB>表記の TSV)> [--limit <文の数>] [--rounds <回数>] [--llama-cpu <CPU の版>]
//                                                                自作の推論(HajimeInference)と llama.cpp で同じ文を採点し，トークンの並び・対数確率の差・1 スレッドの速さを比べる
//
// --zenzai に追加学習したモデルを渡すときは --zenzai-sha256 <ハッシュ> を付ける(リポジトリに書いた値の代わりに，そのハッシュで確かめる)．
// --jinen に新しく学習したモデルを渡すときも同じく --jinen-sha256 <ハッシュ> を付ける
// どの使い方でも --ngram <言語モデル> に加えて --search-table <文字の並びのデータ> [--pair-table <組のデータ> --run-table <まとまりのデータ> [--ranking-table <選び直しの重み>]] [--reading-table <読みの文脈のデータ>] [--search-end always] を付けると，
// Zenzai を使わない文の変換で，言語モデルの点を探索の中で足す(試作．付けなければ今までと同じ)
// どの使い方でも --dictionary <ディレクトリ> を付けると，azooKey に同梱の辞書の代わりにその辞書で変換する(辞書を作り直して比べるため)
// --no-prediction-index を付けると，辞書の語の読みの前方一致の索引(入力中の予測)を作らない(メモリと起動の比べのため)
// --tree-tokens <数> を付けると，検証木の採点で評価するトークンの数をその数に決める(アプリは採点の時間で増減させる．評価の結果を負荷で変えないため)
// --zenzai-profile / --zenzai-topic / --zenzai-style / --zenzai-preference <25 字まで> で，Zenzai に条件のタグを渡して変換する(何も付けなければ今までと同じ)．
// --zenzai-variant xsmall を付けると，--zenzai に渡したモデルを zenz-v3.2-xsmall として確かめて使う．
// --zenzai-fast <xsmall のモデル> と --zenzai-model accurate|fast|combined で，設定の「Zenzai モデル」を試す
// --jinen <Jinen モデル> [--jinen-variant small|xsmall] で，別のモデル(jinen)との合議を試す(ADR 0016 の案 2)．--evaluate と --evaluate-operations で使う
// --jinen と --ngram と --search-table を付けると，合議でAI モデル・言語モデル・探索の点数を足して第 1 候補と候補の並びを決める．
// --no-combined-selection で今までの合議に戻し，--selection-weights <モデルの重み(モデルの数だけ),言語モデル,探索の値,探索の候補に無い表記に足す値> で重みを，
// --selection-search-count <数> で比べる探索の候補の数(変換器が返す 5 件まで)を替える．--notation-margin <点数の差> で，かなを漢字に替えただけの表記を前に出す差を替える(0 で出さない)．モデルの重みは，メインのモデル(Zenzai)，もう一方のモデル(jinen)の順で，
// 1 つだけ渡すとメインのモデルだけで採点する(例: 0.65,0.28,0.16,0.05,1.3 は 2 つのモデル，0.9,0.16,0.05,1.3 は 1 つのモデル)
// --wait-for-models を付けると，時間による切り替え(入力中に Zenzai を使わない・採点と合議を Space で待たない)をやめ，結果を必ず待つ
// --dictionary の辞書に専門用語の辞書(terms.tsv．R-29)があれば，アプリと同じく既定の設定(すべての分野)で使う．--no-terms を付けると使わない
// 絵文字の候補は，アプリと同じくパレットのデータ(data/palette/palette.tsv)から引く．--emoji-source azookey で azooKey の絵文字の辞書から引き(Linux と同じ)，
// --evaluate-operations と --panels では --no-emoji・--emoji-position <何番目>・--emoji-count <数> で絵文字の設定を変える

extension ExactWordPlacement {
    /// --exact-words の値．off は集めない，whole は打った読みの全体だけ，segment は文の一部の文節だけ，無ければ既定
    static func named(_ name: String?) -> ExactWordPlacement? {
        switch name {
        case "off": nil
        case "whole": ExactWordPlacement(whole: standard.whole, segment: nil)
        case "segment": ExactWordPlacement(whole: nil, segment: standard.segment)
        default: standard
        }
    }
}

MainActor.assumeIsolated {
    let arguments = Arguments()
    if CommandLine.arguments.contains("--dump-part-of-speech") {
        print(PartOfSpeechTable.azooKey.text, terminator: "")
        exit(0)
    }
    if let modelPath = arguments.value(of: "--inference-check") {
        // 自作の推論と llama.cpp を比べる(InferenceCheck)．続く引数が文のファイル
        guard let index = CommandLine.arguments.firstIndex(of: "--inference-check"), index + 2 < CommandLine.arguments.count else {
            print("使い方: --inference-check <GGUF> <文のファイル> [--limit <文の数>] [--rounds <回数>] [--llama-cpu <CPU の版>]")
            exit(1)
        }
        do {
            try InferenceCheck.run(modelPath: modelPath, textPath: CommandLine.arguments[index + 2],
                                   limit: arguments.value(of: "--limit").flatMap(Int.init),
                                   rounds: arguments.value(of: "--rounds").flatMap(Int.init) ?? 3,
                                   llamaCPU: arguments.value(of: "--llama-cpu"))
        } catch {
            print("確かめられません: \(error)")
            exit(1)
        }
        exit(0)
    }
    if let file = arguments.value(of: "--evaluate-converter") {
        guard let dictionary = arguments.value(of: "--converter-dictionary") else {
            print("--converter-dictionary <HJCD のファイル> を付けてください")
            exit(1)
        }
        do {
            // --check-aligned: 正解の文が辞書の語だけで作れるかを行ごとに出す
            if CommandLine.arguments.contains("--check-aligned") {
                try ConverterEvaluation.checkAligned(file: file, dictionaryPath: dictionary)
                return
            }
            // --sessions: 自作のエンジンのセッションを，今のエンジンと同じ評価(--evaluate の物差し)で測る
            if CommandLine.arguments.contains("--sessions") {
                try ConverterEvaluation.runSessions(file: file, dictionaryPath: dictionary)
                exit(0)
            }
            try ConverterEvaluation.run(file: file, dictionaryPath: dictionary, printsRows: !CommandLine.arguments.contains("--summary"))
        } catch {
            print("評価用の文を読めません: \(error)")
            exit(1)
        }
        return
    }
    if let samples = arguments.value(of: "--train-connection") {
        guard let dictionary = arguments.value(of: "--converter-dictionary"), let output = arguments.value(of: "--output") else {
            print("--converter-dictionary <HJCD> と --output <書く場所> を付けてください")
            exit(1)
        }
        do {
            try ConnectionTraining.run(samplesPath: samples, dictionaryPath: dictionary, outputPath: output)
        } catch {
            print("接続のコストを学べませんでした: \(error)")
            exit(1)
        }
        return
    }
    if let dictionary = arguments.value(of: "--write-converter-surface-index"), let output = arguments.value(of: "--output") {
        do {
            let result = try SurfaceIndexFile.write(converterDictionary: URL(fileURLWithPath: dictionary), to: URL(fileURLWithPath: output))
            print("表記の索引: \(result.words) 語，\(result.bytes) バイト")
        } catch {
            print("表記の索引を作れませんでした: \(error)")
            exit(1)
        }
        return
    }
    if let dictionary = arguments.value(of: "--write-converter-reading-index"), let output = arguments.value(of: "--output") {
        do {
            let result = try ReadingIndexFile.write(converterDictionary: URL(fileURLWithPath: dictionary), to: URL(fileURLWithPath: output))
            print("予測の索引: \(result.words) 語，\(result.bytes) バイト")
        } catch {
            print("予測の索引を作れませんでした: \(error)")
            exit(1)
        }
        return
    }
    if let dictionary = arguments.value(of: "--write-reading-index") {
        do {
            let directory = URL(fileURLWithPath: dictionary, isDirectory: true)
            let result = try ReadingIndexFile.write(dictionaryDirectory: directory, to: directory.appendingPathComponent(DefaultSettings.readingIndexFileName))
            print("予測の索引: \(result.words) 語，\(result.bytes) バイト")
        } catch {
            print("予測の索引を作れませんでした: \(error)")
            exit(1)
        }
        return
    }
    if let dictionary = arguments.value(of: "--pack-dictionary") {
        do {
            let directory = URL(fileURLWithPath: dictionary, isDirectory: true)
            let output = arguments.value(of: "--output").map { URL(fileURLWithPath: $0) } ?? directory.appendingPathComponent(DictionaryPackFile.name)
            let result = try DictionaryPackFile.write(dictionaryDirectory: directory, to: output)
            print("1 つにまとめました: \(result.nodes) ノードの \(result.words) 語が元の辞書と一致，\(result.bytes) バイト")
        } catch {
            print("辞書を 1 つにまとめられませんでした: \(error)")
            exit(1)
        }
        return
    }
    if let dictionary = arguments.value(of: "--write-surface-index") {
        do {
            let directory = URL(fileURLWithPath: dictionary, isDirectory: true)
            let result = try SurfaceIndexFile.write(dictionaryDirectory: directory, to: directory.appendingPathComponent(DefaultSettings.surfaceIndexFileName))
            print("表記の索引: \(result.words) 語，\(result.bytes) バイト")
        } catch {
            print("表記の索引を作れませんでした: \(error)")
            exit(1)
        }
        return
    }
    if let dictionary = arguments.value(of: "--startup") {
        do {
            try StartupProbe.run(zenzaiPath: arguments.value(of: "--zenzai"), fastZenzaiPath: arguments.value(of: "--zenzai-fast"),
                                 jinenPath: arguments.value(of: "--jinen"), fastJinenPath: arguments.value(of: "--jinen-fast"), dictionaryPath: dictionary,
                                 languageModelPath: arguments.value(of: "--language-model"), searchTablesPath: arguments.value(of: "--search-tables"), recordPath: arguments.value(of: "--verification-record"))
        } catch {
            print("起動できませんでした: \(error)")
            exit(1)
        }
        return
    }
    do {
        let playground = try PlaygroundEngine(zenzaiPath: arguments.value(of: "--zenzai"),
                                              zenzaiVariant: arguments.value(of: "--zenzai-variant").flatMap(ZenzaiModel.Variant.init(rawValue:)) ?? .small,
                                              fastZenzaiPath: arguments.value(of: "--zenzai-fast"),
                                              zenzaiChoice: arguments.value(of: "--zenzai-model").flatMap(ZenzaiModelChoice.init(rawValue:)),
                                              jinenPath: arguments.value(of: "--jinen"),
                                              jinenVariant: arguments.value(of: "--jinen-variant").flatMap(JinenModel.Variant.init(rawValue:)) ?? .small,
                                              fastJinenPath: arguments.value(of: "--jinen-fast"),
                                              dictionaryPath: arguments.value(of: "--dictionary"),
                                              usesTerms: !CommandLine.arguments.contains("--no-terms"))
        defer { playground.removeMemory() }
        // azooKey の fork のエンジンにしか無い設定は，このエンジンのときだけ入れる(自作のエンジンでは何もしない)
        let azooKey = playground.azooKey
        // 時間による切り替えをやめ，言語モデル(Zenzai・jinen)の結果を必ず待つ(負荷で評価の結果が変わらないように)
        if CommandLine.arguments.contains("--wait-for-models") { azooKey?.waitsForModels = true }
        // 打鍵が止まったあとの読み全体の求めを，ほかの処理にやめさせない決まりを使わない(同じバイナリで比べるため)
        if CommandLine.arguments.contains("--no-protect-settled") { ZenzaiHistory.protectsSettledRequest = false }
        // 文節の区切りの決まりのうち，あとから足した分を使わない(足す前と同じバイナリで比べるため)
        if CommandLine.arguments.contains("--legacy-clauses") { ClauseSplitter.usesExtendedRules = false }
        // Zenzai に渡す条件のタグ(手で書いたタグが正解率を上げるかを測る．何も渡さなければ変換の結果は変わらない)
        azooKey?.zenzaiConditions = ZenzaiConditions(profile: arguments.value(of: "--zenzai-profile"), topic: arguments.value(of: "--zenzai-topic"),
                                                             style: arguments.value(of: "--zenzai-style"), preference: arguments.value(of: "--zenzai-preference"))
        // 検証木の採点で評価するトークンの数を決まった数にする(ほかの処理の負荷で並べ替えの結果が変わらないように)
        if let tokens = arguments.value(of: "--tree-tokens").flatMap(Int.init) { azooKey?.candidateTreeTokenLimit = tokens }
        // 合議で点数を足して選ぶのをやめ，今までの合議(2 つのモデルの点数だけで比べる)にする(同じビルドで比べるため)
        if CommandLine.arguments.contains("--no-combined-selection") { azooKey?.usesCombinedSelection = false }
        // 合議で，文がここで終わる見込みを混ぜて 1 番目を決める(0 なら混ぜない．0 以上 1 未満)
        if let value = arguments.value(of: "--sentence-end").flatMap(Double.init), (0..<1).contains(value) { azooKey?.sentenceEndProbability = value }
        // AI を使わない変換でも，文がここで終わる見込みを使う
        if CommandLine.arguments.contains("--sentence-end-classic") { azooKey?.mixesSentenceEndWithoutModels = true }
        // 左の文脈が無い 1 語の名詞を漢字にする規則を切る(同じビルドで比べるため)
        if CommandLine.arguments.contains("--no-contextless-noun") { ContextlessNoun.isEnabled = false }
        // 「いくぞ」を「行くぞ」にする規則を切る(同じビルドで比べるため)
        if CommandLine.arguments.contains("--no-leading-verb") { azooKey?.writesLeadingVerbInKanji = false }
        // 点数を足して選ぶときの重み．データを替えると点数の目盛りが変わるので，データに合わせて決め直した値を渡す
        if let text = arguments.value(of: "--selection-weights") {
            let values = text.split(separator: ",").compactMap { Double($0) }
            // 後ろの 3 つが言語モデル・探索・無い表記の値で，その前がモデルの重み．このエンジンで採点に使えるモデルは 2 つまで
            let tail = 3
            guard values.count == text.split(separator: ",", omittingEmptySubsequences: false).count, (tail + 1...tail + 2).contains(values.count) else {
                print("--selection-weights には 4 つか 5 つの数を , で区切って渡してください(モデルの重みを 1 つか 2 つ,言語モデル,探索の値,探索の候補に無い表記に足す値)")
                exit(1)
            }
            let models = Array(values.dropLast(tail))
            let rest = values.suffix(tail)
            azooKey?.combinedSelectionWeights = .init(models: models, table: rest[rest.startIndex], search: rest[rest.startIndex + 1],
                                                               missing: rest[rest.startIndex + 2])
            // 渡した重みを，学習した重みで選び直した変換にも使う(既定では別の重みを使う)
            azooKey?.learnedSelectionWeights = nil
        }
        // AI に尋ねずに決める点差．off なら，いつも尋ねる
        if let text = arguments.value(of: "--settling-margin") { azooKey?.settlingMargin = Double(text) }
        // 別のモデルに尋ねずに決める点差．off なら，いつも尋ねる
        if let text = arguments.value(of: "--other-margin") { azooKey?.otherModelMargin = Double(text) }
        if let count = arguments.value(of: "--selection-search-count").flatMap(Int.init) { azooKey?.combinedSelectionSearchCount = count }
        // 第 1 候補のかなを漢字に替えただけの表記を前に出す点数の差(0 なら出さない．同じビルドで比べるため)
        if let margin = arguments.value(of: "--notation-margin").flatMap(Double.init) { azooKey?.notationPromotionMargin = margin }
        print("Zenzai: \((azooKey?.usesZenzai ?? false) ? "あり" : "なし")")
        if (azooKey?.arbitrates ?? false) { print("仲裁役: nihongoKit") } else if playground.usesFusion { print("合議: jinen") }
        // 読み<TAB>表記 の行ごとに，表記を読みにそろえられるかを出す(合議で別のモデルの候補が落ちた理由を調べる)
        if let file = arguments.value(of: "--align-check") {
            for line in try String(contentsOfFile: file, encoding: .utf8).split(whereSeparator: \.isNewline) {
                let columns = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                guard columns.count >= 2 else { continue }
                print("\(playground.azooKeyOnly.alignedText(columns[1], reading: columns[0]) ?? "×")\t\(columns[1])")
            }
            return
        }
        print("専門用語の辞書: \(playground.terms == nil ? "なし" : "あり")")
        if let file = arguments.value(of: "--evaluate") {
            Evaluation.conversion(cases: try EvaluationCase.load(from: file), engine: playground.engine, terms: playground.terms,
                                  fusion: playground.usesFusion)
        } else if let file = arguments.value(of: "--evaluate-selection") {
            SelectionEvaluation.run(cases: try EvaluationCase.load(from: file), engine: playground.azooKeyOnly, terms: playground.terms)
        } else if let file = arguments.value(of: "--evaluate-rereading") {
            var cases = try EvaluationCase.load(from: file)
            if let limit = arguments.value(of: "--limit").flatMap(Int.init) { cases = Array(cases.prefix(limit)) }
            // しきい値の「off」はその変換器の候補を見せない，「inf」は絞らない
            func margins(_ name: String, default text: String) -> [Double] {
                (arguments.value(of: name) ?? text).split(separator: ",").compactMap { $0 == "inf" ? Double.infinity : $0 == "off" ? -Double.infinity : Double($0) }
            }
            var readers = Set((arguments.value(of: "--readers") ?? "classic,otherModel").split(separator: ",").compactMap { RereadingReader(rawValue: String($0)) })
            if readers.contains(.otherModel) { readers.insert(.replacedMain) }
            RereadingEvaluation.run(cases: cases, engine: playground.azooKeyOnly, terms: playground.terms, fusion: playground.usesFusion, readers: readers,
                                    scoreMargins: margins("--score-margins", default: "off,0,1,2,3,4,6,inf"),
                                    fusionMargins: margins("--fusion-margins", default: "off,0,1,2,3,4,inf"),
                                    dumps: CommandLine.arguments.contains("--dump"), cutsMiddle: CommandLine.arguments.contains("--middle"))
        } else if let file = arguments.value(of: "--jinen-memory") {
            var cases = try EvaluationCase.load(from: file)
            if let limit = arguments.value(of: "--limit").flatMap(Int.init) { cases = Array(cases.prefix(limit)) }
            JinenMemoryProbe.run(cases: cases, engine: playground.azooKeyOnly, rounds: arguments.value(of: "--rounds").flatMap(Int.init) ?? 3)
        } else if let file = arguments.value(of: "--check-examples") {
            try ExampleFlow.run(file: file, engine: playground.azooKeyOnly, service: playground.typoService, terms: playground.terms,
                                emoji: PlaygroundEmoji.lookup(engine: playground.engine, arguments: arguments), usesFusion: playground.usesFusion)
        } else if let file = arguments.value(of: "--rereading-flow") {
            try RereadingFlow.run(file: file, suffix: arguments.value(of: "--suffix") ?? "", engine: playground.azooKeyOnly, service: playground.typoService,
                                  terms: playground.terms, usesFusion: playground.usesFusion, prints: !CommandLine.arguments.contains("--summary"),
                                  interval: arguments.value(of: "--interval").flatMap(Double.init) ?? 0,
                                  end: arguments.value(of: "--end").flatMap(RereadingFlow.End.init(rawValue:)) ?? .enter,
                                  rereads: !CommandLine.arguments.contains("--no-rereading"))
        } else if let file = arguments.value(of: "--evaluate-typing") {
            TypingEvaluation.run(cases: try EvaluationCase.load(from: file), engine: playground.engine, service: playground.typoService,
                                 terms: playground.terms, usesFusion: playground.usesFusion,
                                 options: .init(interval: arguments.value(of: "--interval").flatMap(Double.init) ?? 100,
                                                quietLimit: arguments.value(of: "--quiet-limit").flatMap(Double.init) ?? TypingLatencyProbe.quietLimit,
                                                pause: arguments.value(of: "--pause").flatMap(Double.init) ?? 1000,
                                                realTime: CommandLine.arguments.contains("--real-time"),
                                                space: CommandLine.arguments.contains("--space"),
                                                candidateLimit: arguments.value(of: "--candidates").flatMap(Int.init) ?? 20,
                                                dumpsList: arguments.value(of: "--dump-list").flatMap(Int.init),
                                                dumpsWhole: arguments.value(of: "--dump-parts")?.contains("list") ?? true,
                                                exactWords: ExactWordPlacement.named(arguments.value(of: "--exact-words")),
                                                dumpsSegments: arguments.value(of: "--dump-parts")?.contains("segments") ?? true))
        } else if let file = arguments.value(of: "--evaluate-stability") {
            // 確定せずに取り消しながら同じ文を --rounds 回ずつ打ち，表示が回ごとに変わらないかを確かめる．--intervals 40,80,120 (ミリ秒)，
            // --learned よみ=表記,… で先に学ばせる語，--in-order で文の順を替えない，--print-rounds で回ごとの表示を出す．
            // --stepped は時間を置かず，変換と合議がどのキーより先に終わるかの順を回ごとに替えて打つ(マシンの負荷に依らない)．--slow-model を付けると，
            // 入力中の表示に Zenzai を使わない遅い PC の段取りにする
            let learned = (arguments.value(of: "--learned") ?? "").split(separator: ",").map { $0.split(separator: "=").map(String.init) }
            if CommandLine.arguments.contains("--stepped") { playground.azooKeyOnly.typingBudget = CommandLine.arguments.contains("--slow-model") ? 0 : 1e6 }
            try StabilityEvaluation.run(file: file, engine: playground.azooKeyOnly, service: playground.typoService, terms: playground.terms, usesFusion: playground.usesFusion,
                                        options: .init(stepped: CommandLine.arguments.contains("--stepped"),
                                                       intervals: (arguments.value(of: "--intervals") ?? "40,80,120").split(separator: ",").compactMap { Double($0) },
                                                       rounds: arguments.value(of: "--rounds").flatMap(Int.init) ?? 30,
                                                       pause: arguments.value(of: "--pause").flatMap(Double.init) ?? 700,
                                                       settle: arguments.value(of: "--settle-wait").flatMap(Double.init) ?? 300,
                                                       settleDelay: arguments.value(of: "--settle-delay").flatMap(Double.init),
                                                       timeScale: arguments.value(of: "--time-scale").flatMap(Double.init) ?? 1,
                                                       learned: learned.filter { $0.count == 2 }.map { ($0[0], $0[1]) },
                                                       shuffles: !CommandLine.arguments.contains("--in-order"),
                                                       prints: CommandLine.arguments.contains("--print-rounds")))
        } else if let file = arguments.value(of: "--evaluate-settling") {
            let names = arguments.value(of: "--scenarios")?.split(separator: ",").map(String.init)
            SettlingEvaluation.run(cases: try EvaluationCase.load(from: file), engine: playground.azooKeyOnly, service: playground.typoService,
                                   terms: playground.terms, usesFusion: playground.usesFusion,
                                   interval: arguments.value(of: "--interval").flatMap(Double.init) ?? 120,
                                   followDelay: arguments.value(of: "--follow-delay").flatMap(Double.init)
                                       ?? arguments.value(of: "--interval").flatMap(Double.init) ?? 120,
                                   scenarios: names?.compactMap(SettlingEvaluation.Scenario.init(rawValue:)) ?? SettlingEvaluation.Scenario.allCases)
        } else if let file = arguments.value(of: "--evaluate-flicker") {
            // 確定せずに打ち続けたあいだの表示の移り変わりと，途中と終わりの Enter・Space の結果を書き出す．--interval 80 (ミリ秒)，
            // --stepped で時間を置かず 1 キーごとに AI の変換が届くのを待つ，--commit-points 5 で途中の 5 か所で Enter，--finish space,enter で打ち終えて止まったあとに押すキー(空なら押さない)
            FlickerEvaluation.run(cases: try EvaluationCase.load(from: file), engine: playground.azooKeyOnly, service: playground.typoService,
                                  terms: playground.terms, usesFusion: playground.usesFusion,
                                  options: .init(interval: arguments.value(of: "--interval").flatMap(Double.init) ?? 80,
                                                 stepped: CommandLine.arguments.contains("--stepped"),
                                                 commitPoints: arguments.value(of: "--commit-points").flatMap(Int.init) ?? 0,
                                                 finishes: Set((arguments.value(of: "--finish") ?? "space,enter").split(separator: ",").map(String.init))))
        } else if let file = arguments.value(of: "--typing-latency") {
            // 決まった間隔でキーが届いたときの遅れを測る．--intervals 40,80,120 (ミリ秒)，--trace で遅れたキー(--trace-threshold ミリ秒を超えたもの．既定 16)を出す．
            // 文の中の「|」は打鍵の止まり(--pause ミリ秒．既定 700)，空白は Space，「⎋」は Esc，「⌫」は Backspace，「⇥」は Tab．--rereading で読み直しを使う(止まりは 1 秒より長くする)．--blocking を付けると，打っているあいだの変換をキーの処理の中で待つ(裏で求める前の作りと比べる)．
            // --cpu-time を付けると，キーの処理を CPU の時間で測る(混んでいるマシンで，速くする変更の前後を比べるため．--blocking と合わせて使う)．
            // --ledger-readings <ファイル> を付けると，直した変換の記録を使う組み立てにして，ファイルの読み(1 行に 1 つ)で最大の行数まで記録を入れて測る．
            // --no-prepare を付けると，打鍵が止まったあとの処理に使う変換も，その処理の中で待つ．--settle-delay と --correction-delay(秒)で
            // 設定の「ライブ変換で漢字にするまで」「打ち間違いを見直すまで」を変える．--trace-display で，組み立て中の文字を出し直した時刻ときっかけを出す
            let intervals = (arguments.value(of: "--intervals") ?? "40,80,120,180").split(separator: ",").compactMap { Double($0) }
            try TypingLatencyProbe.run(file: file, intervals: intervals, engine: playground.engine, service: playground.typoService,
                                       terms: playground.terms, usesFusion: playground.usesFusion, trace: CommandLine.arguments.contains("--trace"),
                                       traceThreshold: arguments.value(of: "--trace-threshold").flatMap(Double.init) ?? 16,
                                       defers: !CommandLine.arguments.contains("--blocking"),
                                       pause: arguments.value(of: "--pause").flatMap(Double.init) ?? 700,
                                       printsText: CommandLine.arguments.contains("--print-text"),
                                       tracesDisplay: CommandLine.arguments.contains("--trace-display"),
                                       settleDelay: arguments.value(of: "--settle-delay").flatMap(Double.init),
                                       correctionDelay: arguments.value(of: "--correction-delay").flatMap(Double.init),
                                       prepares: !CommandLine.arguments.contains("--no-prepare"),
                                       rereads: CommandLine.arguments.contains("--rereading"),
                                       memoryReturnInterval: arguments.value(of: "--return-memory").flatMap(Int.init).flatMap { $0 > 0 ? $0 : nil },
                                       measuresCPUTime: CommandLine.arguments.contains("--cpu-time"),
                                       ledgerReadings: try arguments.value(of: "--ledger-readings").map {
                                           try String(contentsOfFile: $0, encoding: .utf8).split(whereSeparator: \.isNewline).map(String.init)
                                       })
        } else if let file = arguments.value(of: "--evaluate-operations") {
            let presentations = (arguments.value(of: "--presentation") ?? CandidatePresentation.allCases.map(\.rawValue).joined(separator: ","))
                .split(separator: ",").compactMap { CandidatePresentation(rawValue: String($0)) }
            // --shard k/n で n 個に分けた k 番目(0 から)だけを測る．分けて並べて動かし，結果をつなげる(1 文に数秒かかるため)
            var cases = try EvaluationCase.load(from: file)
            if let shard = arguments.value(of: "--shard")?.split(separator: "/").compactMap({ Int($0) }), shard.count == 2, shard[1] > 0 {
                cases = cases.enumerated().filter { $0.offset % shard[1] == shard[0] }.map(\.element)
            }
            OperationEvaluation.run(cases: cases, engine: playground.engine, presentations: presentations,
                                    warmsBeforeSpace: CommandLine.arguments.contains("--warm-before-space"),
                                    reranking: !CommandLine.arguments.contains("--no-reranking"),
                                    emoji: PlaygroundEmoji.lookup(engine: playground.engine, arguments: arguments)) { PlaygroundEmoji.adjust(&$0, arguments: arguments) }
        } else if let file = arguments.value(of: "--evaluate-learning-sequence") {
            LearningEvaluation.runSequence(cases: try EvaluationCase.load(from: file), engine: playground.azooKeyOnly,
                                           condition: arguments.value(of: "--learning").flatMap(LearningEvaluation.Condition.init(rawValue:)) ?? .current,
                                           emoji: PlaygroundEmoji.lookup(engine: playground.engine, arguments: arguments))
        } else if let file = arguments.value(of: "--evaluate-learning") {
            LearningEvaluation.run(cases: try LearningCase.load(from: file), engine: playground.azooKeyOnly,
                                   condition: arguments.value(of: "--learning").flatMap(LearningEvaluation.Condition.init(rawValue:)) ?? .current,
                                   fusion: playground.usesFusion, flushes: !CommandLine.arguments.contains("--no-flush"),
                                   emoji: PlaygroundEmoji.lookup(engine: playground.engine, arguments: arguments))
        } else if let file = arguments.value(of: "--evaluate-learning-typos") {
            try LearningTypoEvaluation.run(file: file, engine: playground.azooKeyOnly, emoji: PlaygroundEmoji.lookup(engine: playground.engine, arguments: arguments),
                                           commits: arguments.value(of: "--commits").flatMap(Int.init) ?? 1)
        } else if let file = arguments.value(of: "--evaluate-segments") {
            // Space の直後の文節の区切りを，読みの長さと一緒に書き出す．--settle で続く処理のあと，--resize で文節を縮めて伸ばしたあと，--live でライブ変換の表示も書き出す
            SegmentEvaluation.run(cases: try EvaluationCase.load(from: file), engine: playground.azooKeyOnly,
                                  resizes: CommandLine.arguments.contains("--resize"), live: CommandLine.arguments.contains("--live"),
                                  settles: CommandLine.arguments.contains("--settle"), dumpsWords: CommandLine.arguments.contains("--dump-words"),
                                  emoji: PlaygroundEmoji.lookup(engine: playground.engine, arguments: arguments))
        } else if let file = arguments.value(of: "--replay-segments") {
            // --evaluate-segments --dump-words の出力から，文の変換をやり直さずに文節の区切りだけを求め直す(Space と同じ区切り方)
            try SegmentEvaluation.replay(file: file, engine: playground.azooKeyOnly, emoji: PlaygroundEmoji.lookup(engine: playground.engine, arguments: arguments))
        } else if let file = arguments.value(of: "--bench-jinen") {
            Evaluation.benchJinen(cases: try EvaluationCase.load(from: file), engine: playground.azooKeyOnly)
        } else if let file = arguments.value(of: "--bench-scoring") {
            Evaluation.benchScoring(cases: try EvaluationCase.load(from: file), engine: playground.azooKeyOnly,
                                    repeats: arguments.value(of: "--repeat").flatMap(Int.init) ?? 5)
        } else if let file = arguments.value(of: "--score-texts") {
            try Evaluation.scoreTexts(file: file, engine: playground.azooKeyOnly)
        } else if let file = arguments.value(of: "--dump-partials") {
            // 自作のエンジン(--converter-dictionary)でも，今のエンジンでも書き出す
            Evaluation.dumpPartials(cases: try EvaluationCase.load(from: file), engine: playground.engine,
                                    count: arguments.value(of: "--count").flatMap(Int.init) ?? DefaultSettings.candidateTreeCandidateLimit,
                                    cuts: arguments.value(of: "--cuts").flatMap(Int.init) ?? 2,
                                    low: arguments.value(of: "--low").flatMap(Double.init) ?? 0.3,
                                    high: arguments.value(of: "--high").flatMap(Double.init) ?? 0.9,
                                    shortShare: arguments.value(of: "--short-share").flatMap(Double.init) ?? 0)
        } else if let file = arguments.value(of: "--dump-arbiter") {
            Evaluation.dumpArbiter(cases: try EvaluationCase.load(from: file), set: URL(fileURLWithPath: file).deletingPathExtension().lastPathComponent,
                                   engine: playground.azooKeyOnly, terms: playground.terms)
        } else if let file = arguments.value(of: "--dump-swaps") {
            Evaluation.dumpSwaps(cases: try EvaluationCase.load(from: file), engine: playground.azooKeyOnly,
                                 count: arguments.value(of: "--count").flatMap(Int.init) ?? DefaultSettings.candidateTreeCandidateLimit,
                                 alternatives: arguments.value(of: "--alternatives").flatMap(Int.init) ?? 8)
        } else if let file = arguments.value(of: "--dump-ranked") {
            Evaluation.dumpRanked(cases: try EvaluationCase.load(from: file), engine: playground.azooKeyOnly,
                                  count: arguments.value(of: "--count").flatMap(Int.init) ?? DefaultSettings.candidateTreeCandidateLimit)
        } else if let file = arguments.value(of: "--dump-candidates") {
            Evaluation.dump(cases: try EvaluationCase.load(from: file), engine: playground.azooKeyOnly, scores: CommandLine.arguments.contains("--score"))
        } else if let file = arguments.value(of: "--evaluate-live") {
            Evaluation.live(cases: try EvaluationCase.load(from: file), engine: playground.azooKeyOnly)
        } else if let file = arguments.value(of: "--evaluate-typo") {
            try Evaluation.typo(file: file, engine: playground.engine, service: playground.typoService,
                                typingInterval: arguments.value(of: "--typing-interval").flatMap(Double.init),
                                interruptInterval: arguments.value(of: "--interrupts").flatMap(Double.init))
        } else if let file = arguments.value(of: "--language-key-times") {
            try Evaluation.languageKeyTimes(file: file, line: arguments.value(of: "--line").flatMap(Int.init) ?? 1,
                                            idles: CommandLine.arguments.contains("--idle"), settles: CommandLine.arguments.contains("--settle"),
                                            engine: playground.engine)
        } else if let file = arguments.value(of: "--evaluate-language") {
            // --input-style romaji でローマ字入力，--as-app でアプリと同じ辞書と変換器(英語の語の辞書を含む)にする
            // 打ったキーの「‥」で打ち間違いの見直しまで進める．--review-at-pause を付けると「…」でも見直しまで進める
            try Evaluation.language(file: file, engine: playground.engine, service: playground.typoService,
                                    style: arguments.value(of: "--input-style").flatMap(InputStyle.init(rawValue:)) ?? .englishAuto,
                                    asApp: CommandLine.arguments.contains("--as-app"),
                                    reviewsAtPause: CommandLine.arguments.contains("--review-at-pause"))
        } else if let file = arguments.value(of: "--evaluate-nasal") {
            try NasalEvaluation.run(file: file, engine: playground.azooKeyOnly, service: playground.typoService,
                                    hidesSuggestions: CommandLine.arguments.contains("--no-suggestions"))
        } else if let file = arguments.value(of: "--single-nasal-adoptions") {
            // ReadingCorrector と同じ条件(1 つだけの n に絞り，DefaultSettings.singleNasalAdoptionGain 以上)で，読み替えて 1 番目にする行を出す．
            // 出した行以外は，この機能の前と同じ読みで変換する．時間は 1 行ごとの読み替えの探索にかかった CPU の時間(ミリ秒)
            let session = playground.azooKeyOnly.makeEvaluationSession()
            var rows = 0, adopted = 0
            var times: [Double] = []
            for line in try String(contentsOfFile: file, encoding: .utf8).split(separator: "\n") where !line.hasPrefix("#") {
                let keys = String(line.split(separator: "\t", omittingEmptySubsequences: false).first ?? "")
                guard keys.count >= DefaultSettings.minimumKeysForNasalRereading, NasalRereading.isPossible(in: keys) else { rows += 1; continue }
                rows += 1
                let start = processCPUMilliseconds()
                let reread = NasalRereading.reread(keys: keys, minimumGain: DefaultSettings.singleNasalAdoptionGain,
                                                   isAllowed: { NasalRereading.isSingleNasalBeforeY(position: $0, in: keys) }, plausibility: session.plausibility(of:))
                times.append(processCPUMilliseconds() - start)
                if let reread, reread.addsSingleNasal {
                    adopted += 1
                    print("採用\t\(rows)\t" + String(format: "%.2f", reread.gain))
                }
            }
            times.sort()
            let median = times.isEmpty ? 0 : times[times.count / 2]
            let p95 = times.isEmpty ? 0 : times[min(times.count - 1, times.count * 95 / 100)]
            print("行数 \(rows)  読み替えを試した行 \(times.count)  採用 \(adopted)  探索の CPU 時間 中央値 \(String(format: "%.2f", median)) ms  95% \(String(format: "%.2f", p95)) ms  最大 \(String(format: "%.2f", times.last ?? 0)) ms")
        } else if let keys = arguments.value(of: "--nasal-gains") {
            // 「nn」のあとの母音を な行に読み替えた読みと，変換のもっともらしさの差(境目を決めるため)．キーはコンマで区切る
            let session = playground.azooKeyOnly.makeEvaluationSession()
            for key in keys.split(separator: ",").map(String.init) {
                let reread = NasalRereading.reread(keys: key, minimumGain: -.infinity, plausibility: session.plausibility(of:))
                print(key + "\t" + (reread.map { String(format: "%.2f\t%@", $0.gain, $0.reading) } ?? "-"))
            }
        } else if let file = arguments.value(of: "--correction-features") {
            try Evaluation.correctionFeatures(file: file, engine: playground.azooKeyOnly, service: playground.typoService)
        } else if let file = arguments.value(of: "--english-terms") {
            // 英語の語の辞書の語を打ったときの読みと候補．日本語の語を打った人に英語の語が先に出ないか確かめる(make english-terms)
            try EnglishTermCheck.run(file: file, engine: playground.azooKeyOnly)
        } else if let file = arguments.value(of: "--onboarding") {
            // 初期設定ウィザードの見本を本物のエンジンで動かす(make onboarding-scenes)
            try OnboardingReplay.run(file: file, playground: playground)
        } else if let path = arguments.value(of: "--reconversions"), let dictionary = arguments.value(of: "--dictionary") {
            try ReconversionEvaluation.run(path: path, dictionary: dictionary, engine: playground.azooKeyOnly, lexicon: WordListLexicon(),
                                           shows: CommandLine.arguments.contains("--show"), readingsOnly: CommandLine.arguments.contains("--readings-only"))
        } else if let readings = arguments.value(of: "--panels") {
            PanelDump.run(readings: readings.split(separator: ",").map(String.init), engine: playground.azooKeyOnly,
                          emoji: PlaygroundEmoji.lookup(engine: playground.engine, arguments: arguments)) { settings in
                if CommandLine.arguments.contains("--no-reranking") { settings.candidateReranking = false }
                if CommandLine.arguments.contains("--no-context") { settings.contextualSegmentCandidates = false }
                PlaygroundEmoji.adjust(&settings, arguments: arguments)
            }
        } else if let readings = arguments.value(of: "--words") {
            // 読みを変換したときの語の並び(文節の区切りと，先頭の語の候補を作るのに使う)
            let session = playground.azooKeyOnly.makeEvaluationSession()
            for reading in readings.split(separator: ",").map(String.init) {
                // 語のあとの印: 頭が 名(名詞) 用(名詞のほかの自立語) 助(助詞) 接(接続助詞)，付(付属語だけ)，終わりが 助(助詞) 終(終助詞) 活(動詞・形容詞) 副(後ろの名詞にかからない形)．
                // 「読み=表記」と書くと，その表記を読みにそろえたときの語の並びを出す
                func flags(_ word: Candidate.Word) -> String {
                    (word.startsWithNoun ? "名" : "") + (word.startsWithPredicate ? "用" : "") + (word.startsWithParticle ? "助" : "")
                        + (word.startsWithConjunctiveParticle ? "接" : "") + (word.isFunctionWord ? "付" : "") + (word.endsWithParticle ? "/助" : "")
                        + (word.endsWithSentenceFinalParticle ? "/終" : "") + (word.endsWithInflectedWord ? "/活" : "") + (word.cannotModifyNoun ? "/副" : "")
                }
                if let mark = reading.firstIndex(of: "=") {
                    let words = session.alignedWords(of: String(reading[reading.index(after: mark)...]), reading: String(reading[..<mark])) ?? []
                    print(reading, "→", words.map { "\($0.text)(\($0.readingCount)\(flags($0)))" }.joined(separator: " | "))
                    continue
                }
                print(reading, "→", session.segmentationWords(for: reading).map { "\($0.text)(\($0.readingCount)\(flags($0)))" }.joined(separator: " | "))
                print("  文節:", ClauseSplitter.clauses(of: session.segmentationWords(for: reading), reading: reading).map(\.text).joined(separator: "｜"))
            }
        } else if let readings = arguments.value(of: "--split") {
            // 文節を区切る(⇧↓)ときに区切れる位置
            let session = playground.azooKeyOnly.makeEvaluationSession()
            let clock = ContinuousClock()
            for reading in readings.split(separator: ",").map(String.init) {
                var split = SegmentSplitter.Split(positions: [], pieces: [])
                let time = clock.measure {
                    let shown = session.segmentationWords(for: reading).map(\.text).joined()
                    split = SegmentSplitter.split(
                        shown: shown, reading: reading,
                        candidates: { part in session.dictionaryCandidates(for: part).filter { $0.readingCount == part.count }.map(\.text) },
                        words: session.segmentationWords(for:))
                }
                print(reading, "→", split.pieces.joined(separator: "｜"), " (\(time))")
            }
        } else if let file = arguments.value(of: "--prediction-flow") {
            // 入力中の予測を Tab で確定する操作の流れ．--live on|off でライブ変換，--display always|whenLiveConversionOff で入力中の予測の設定
            try PredictionFlow.run(file: file, engine: playground.azooKeyOnly, terms: playground.terms, liveConversion: arguments.value(of: "--live") != "off",
                                   display: arguments.value(of: "--display").flatMap(PredictionDisplay.init(rawValue:)) ?? .always)
        } else if let name = arguments.value(of: "--layout-flow"), let file = arguments.value(of: "--sentences") {
            // 同梱の同時打鍵・シフトの配列で文を打つキーの列を作り，入力セッションに流して，出るかなを確かめる
            try LayoutFlow.run(layout: name, file: file, engine: playground.azooKeyOnly, terms: playground.terms)
        } else if let file = arguments.value(of: "--suggestion-flow") {
            // 入力中の候補のウィンドウの操作の流れ(子音を打ちかけているときの Tab・↓・番号キーなど)．--live on|off でライブ変換
            try SuggestionFlow.run(file: file, engine: playground.azooKeyOnly, terms: playground.terms, liveConversion: arguments.value(of: "--live") != "off")
        } else if let file = arguments.value(of: "--dump-predictions") {
            // 文の中の語を前から打っていったときの予測を，求め方つきで JSON Lines に出す(入力中の予測の条件を決めるため)．
            // --index off で索引からの予測を止める．--limit <語の数>，--shard-step <n> で文の番号が n の倍数の文だけ
            var tuning = PredictionTuning.standard
            tuning.usesIndex = arguments.value(of: "--index") != "off"
            tuning.minimumPrefix = arguments.value(of: "--min-prefix").flatMap(Int.init) ?? 1
            tuning.count = arguments.value(of: "--index-count").flatMap(Int.init) ?? 8
            tuning.lookbackWords = arguments.value(of: "--lookback").flatMap(Int.init) ?? tuning.lookbackWords
            tuning.minimumScore = -.infinity
            try PredictionEvaluation.run(file: file, engine: playground.azooKeyOnly, limit: arguments.value(of: "--limit").flatMap(Int.init),
                                         step: arguments.value(of: "--shard-step").flatMap(Int.init) ?? 1,
                                         offset: arguments.value(of: "--shard-offset").flatMap(Int.init) ?? 0, tuning: tuning, waitForIndex: true)
        } else if let readings = arguments.value(of: "--plausibility") {
            // 読みごとの変換のもっともらしさと，求めるのにかかる時間
            let session = playground.azooKeyOnly.makeEvaluationSession()
            let clock = ContinuousClock()
            for reading in readings.split(separator: ",").map(String.init) {
                var score = 0.0
                let time = clock.measure { score = session.plausibility(of: reading) }
                print(String(format: "%8.2f  %@  ", score, reading), time)
            }
        } else if let keys = arguments.value(of: "--typo-candidates") {
            // 打ったキーに対する訂正の候補と点数(補正の手間を調べるため)
            let session = playground.azooKeyOnly.makeEvaluationSession()
            for correction in session.typoCorrections(forKeys: keys).prefix(40) {
                let reading = KanaWidth.hiragana(from: correction.reading)
                print(String(format: "%7.2f  手間 %5.2f  変換 %7.2f  %@  %@", correction.score, correction.cost, session.plausibility(of: reading),
                             correction.keys, correction.reading))
            }
        } else {
            Interactive.run(engine: playground.azooKeyOnly, emoji: PlaygroundEmoji.lookup(engine: playground.engine, arguments: arguments))
        }
    } catch {
        print("起動できませんでした: \(error)")
        exit(1)
    }
    // 裏の推論が続いているうちに静的な変数を片づけると，終わるときに落ちることがあるので，片づけずに終える
    fflush(nil)
    #if os(Windows)
    exit(0)
    #else
    _exit(0)
    #endif
}
