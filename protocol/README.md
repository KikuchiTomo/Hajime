# protocol

Windows の TSF の DLL・候補ウィンドウと `hajime-engine-host` のあいだのメッセージの定義を置く．
形式は，先頭にメッセージの長さを付けた JSON(ADR 0010)．

| ファイル | 中身 |
|---|---|
| `schema.json` | メッセージの型の定義 |
| `fixtures/messages.json` | メッセージの例．Swift と Rust の両方のテストが読み込み，型に直してから書き出し直して，同じ JSON になることを確認する |

## 型を変更する

1. `schema.json` を変更する
2. `make protocol` で Swift と Rust の型を再生成する
   - Swift: `core/Sources/HajimeIPC/Generated/WireMessages.swift`．core の `KeyEvent` などとの名前の衝突を避けるため，名前の前に `Wire` を付ける
   - Rust: `apps/windows/crates/ipc/src/generated.rs`
3. 追加した型やケースを `fixtures/messages.json` に追加する
4. 互換性のない変更(名前の変更，必須フィールドの追加)では `version` を 1 つ上げる．DLL とエンジンのバージョンが違えば接続を拒否する
5. リクエストの追加だけなら `version` は上げない．追加したリクエストを知らない前のバージョンのエンジンは，リクエストを読み取れず，応答を返さずに接続を閉じる．送る側は，応答の前に接続が閉じたら未対応として扱う(設定画面の `EngineStore::read_linked_dictionaries`)

生成されたファイルは手で編集しない．定義と一致しているかは `make check` が確認する．

## リクエストを受ける接続

エンジンに接続するのは，入力先のアプリに読み込まれた DLL(Linux は Fcitx 5 のアドオンと IBus のエンジン)，候補ウィンドウ，設定画面，コマンド(`hajime-ime`．R-40)の 4 種類．エンジンは接続元のプロセスの実行ファイルで見分ける．

設定・ユーザー辞書・辞書の読み書き，パスを渡すファイルの読み書き，同期，学習と記録の消去は，設定画面の接続だけで受ける．ほかの接続には `error` の `malformed` を返す．
入力先のアプリにはサンドボックスで動くものもあり，エンジンを通してファイルや設定に触れられないようにするため．どのリクエストが対象かは `WireRequestBody.isForSettingsApp` に書く(リクエストを追加したら，どちらかを選ぶ)．
コマンドの接続では，コマンドが使うリクエスト(`WireRequestBody.isForCommand`)だけを受ける．Windows では，サンドボックス(AppContainer)の中で動くコマンドからのリクエストを，入力先のアプリと同じく断る．
入力メニューに使う `readSettings` と，語と読みを渡して登録の画面を開く `openWordRegistration` は，入力先のアプリの接続でも受ける．

## 定義の書き方

`types` に型を並べる．`kind` は次の 3 種類．

| kind | 意味 | JSON の形 |
|---|---|---|
| `struct` | フィールド(`fields`)の組 | `{"name": 値, ...}` |
| `enum` | 文字列の値のどれか(`cases`) | `"japanese"` |
| `union` | ケースごとに異なるフィールドを持つ(`cases`) | `{"<tag>": "ケース名", "フィールド名": 値, ...}` |

フィールドの型は `bool`・`string`・`u8`・`u32`・`i32`・`f64` と，定義した型の名前．`[T]` は配列，末尾の `?` は省略可能な値を表す．
名前は，型を PascalCase，フィールドとケースを camelCase で書く．

## メッセージの流れ

```
TSF の DLL ──Request──→ hajime-engine-host ──UiCommand──→ 候補ウィンドウ
           ←─Response──
```

### キーと候補

- DLL はキーを `key` で送り，返ってきた `edit` の `operations` を入力欄に反映する．`state` は OnTestKeyDown に応答するためのコピー
- 候補・分岐図・案内・モード表示は，エンジンが候補ウィンドウに直接送る．DLL は入力位置(`caret`)だけを通知する
- 候補のタグがユーザー辞書の語のコメントのときは，一覧の行に `hasComment`，分岐図の枝に `alternativeComments` を付ける．候補ウィンドウはタグを押せるようにし，押されたら `chooseCandidate` の `comment` で返す．エンジンは候補の代わりにコメントを入力する

### 遅いエンジンを待つ

- 返事が遅いとき，DLL は別の接続から `progress` を送り，エンジンがこれまでに計算した量を尋ねる．量が増えているあいだは，何秒でも返事を待つ．`engineStallMilliseconds` のあいだ増えなければ，止まったとみなして接続し直す
- エンジンは `hello` と `progress` に，メインスレッドを通さず接続のスレッドで応答する．キーの処理に時間がかかっているときにも応答するため
- 接続し直すとき，DLL は入力欄に出ている文字をそのまま確定し，応答の無いキーを新しいセッションに送り直す．打った文字は失わない

### Linux の Fcitx 5 のアドオン

Wayland には，候補ウィンドウを入力位置に配置できない入力欄がある．アドオンはこの入力欄のために，`openClientSession` でクライアント側が候補を表示するセッションを開く．

- エンジンはこのセッションの候補の指示(`UiCommand`)を，候補ウィンドウではなくアドオンのソケット(`candidate-panel`)に送る．アドオンはそれを Fcitx 5 の候補の一覧に表示する
- 一覧で押された候補は，セッションを開いた接続から `chooseCandidate` で返す
- `drawsWindow` を真にして開くと，エンジンは候補ウィンドウ向けのセッションと同じ内容の指示を送る．分岐図の先の枝と長い文のまとまりも含む．アドオンが，入力位置のポップアップ(Wayland の `zwp_input_popup_surface_v2`)に候補ウィンドウと同じ内容を自分で描画するときに使う．このポップアップを作れるのはインプットメソッドだけである
- 先の枝を左側に表示しているかは，セッションを開いた接続から `branchLayout` で通知する
- アドオンはスクリーンリーダー向けの API を持たないので，読み上げる文はセッションを開いた接続から `announce` で渡す．エンジンはそれを `UiCommand` の `announce` で候補ウィンドウに送り，候補ウィンドウがスクリーンリーダーに出力する．候補ウィンドウが自分の内容を読み上げるときと同じ経路を使う

### 入力中の読み

入力中の読みの表示(R-31)は，エンジンが `showReading` で候補ウィンドウに指示する．`reading` を省略すると非表示になる．候補を隠す指示(`hide`)では消えない．

- `anchor` は入力中の文字全体の位置．候補ウィンドウは，その行の上に読みのウィンドウを配置する．行の上は，候補や予測のウィンドウと重ならない側である
- クライアント側が候補を描画するセッション(`drawsWindow`)にも同じ指示を送る．アドオンは入力位置のポップアップの最上部に読みの帯を描画する

### 単語の登録と入力メニュー

- 単語の登録(R-21)は，エンジンが edit の `requestWordRegistration` で要求する．DLL は入力先で選択中の文字と読みを `openWordRegistration` で送る
- エンジンは語と読みを保持し，設定画面を `--page dictionary --register-word` で起動する．設定画面は `takeWordRegistration` で 1 度だけ受け取る．語と読みは起動引数に含めない
- 入力メニューのキーが押されると，エンジンは edit の `showMenu` を返し，DLL が入力位置に入力メニューを表示する
- `requestWordRegistration` と `showMenu` は，`FieldContext` の `canRequestWordRegistration`・`canShowMenu` で対応を通知した DLL にだけ送る

### コマンド

- コマンドは `readControlStatus` で，エンジンのバージョンと，今の入力先の入力モードを読む．入力先が無ければ `mode` を省く．今の入力先は，最後に `activate` か `key` か `leaves` が偽の `deactivate` を送ったセッションで，ほかの `deactivate` か，`leaves` が真の `abandon` で無くなる
- `selectMode` を受けたエンジンは，入力欄を担当するプロセス(Fcitx 5 のアドオンと IBus のエンジン)に UiCommand の `selectMode` を送る．担当するプロセスが `setMode` で切り替えるので，応答の時点ではまだ変わっていない．コマンドは，変わるまで `readControlStatus` を繰り返す
- Windows の DLL にはエンジンから指示を送る接続が無い．コマンドが OS の入力モードを変え，DLL が `setMode` で知らせる
- 大きすぎて送れない応答は，コマンドには `error` の `tooLarge` で返す(ほかの接続は閉じる)

### パレット

- 絵文字と記号のパレット(R-26)も，エンジンが `showPalette`・`hidePalette` で候補ウィンドウに指示する
- 候補ウィンドウでマウス操作した対象は `choosePalette` で返す．エンジンは DLL の次の `wake` で，キー入力と同じように処理する
- パレットを開いているあいだは，状態の `isComposing` を真にして，DLL にすべてのキーを送らせる
- 入力メニューの「絵文字と記号」は，DLL が `openPalette` で要求する．手書き入力の `openHandwriting` と同じく edit で返り，前回表示していた種類で開く．メニューに表示するかは設定の `palette` で決まる

### 設定画面

- 設定画面(`hajime-settings.exe`)は，`readSettingsFields`・`writeSettingsFields` で設定の項目を読み書きする．名前と JSON の形は設定ファイル(`settings.json`)と同じ．値は JSON のオブジェクトを文字列にしたもので，項目を追加しても定義は変更しない
- キー設定のプリセットは `readKeymapPreset` で要求する．キー設定の表の検査は `checkKeymap` で要求し，使われない行，文字を入力できなくなる行，キーのない確定と取り消しが返る
- 設定ファイルの外にあるものは，別のリクエストで扱う

| 対象 | リクエスト |
|---|---|
| 学習のリセット | `resetLearning` |
| 使い方の記録 | `readUsage`・`resetUsage` |
| 英語と日本語の「試す」 | `previewLanguage` |
| ユーザー辞書 | `readUserDictionary`・`addUserDictionaryEntry`・`removeUserDictionaryEntry`・`mergeUserDictionary` |
| 追加の語彙 | `readExtraVocabulary`・`installExtraVocabulary`・`removeExtraVocabulary` |
| リンクした辞書 | `readLinkedDictionaries`・`addLinkedDictionary`・`removeLinkedDictionary`・`setLinkedDictionaryEnabled`・`reloadLinkedDictionaries` |

ユーザー辞書は大きくなるので `readSettingsFields` では読まない．`readUserDictionary` はページ単位で読み，1 回に 500 語まで返す．`mergeUserDictionary` はインポートに使う．
語の品詞 `wordClass` とコメント `comment` は省略できる．品詞を省略した語は名詞として登録する．
同じ読みと語を別の品詞で追加すると品詞を上書きする．削除するときは品詞を区別しない．

追加の語彙は，同梱の辞書の代わりに使う大きい辞書．どのリクエストも，変更後の状態を `extraVocabulary` で返す．

- `installExtraVocabulary` は，利用者が選んだ配布物のファイルを確認して展開する．エンジンは通信しない．ファイルのインポートと同じ待ち時間で待ち，同時に受け付けるのはファイルの読み書きと合わせて 1 つだけ．配布物でないファイルには `fileFailed` の `notVocabulary` を返し，何も変更しない
- 入れた辞書と消した辞書は，次にエンジンが起動したときから反映する．`state` の `startsNextTime` と `endsNextTime` がその途中の状態
- 起動時の確認に失敗したときは同梱の辞書を使い，`state` が `rejected` になる

リンクした辞書は，利用者が管理する辞書のファイルを読み取り専用で参照するもの．一覧はエンジンが端末ごとのファイルに保存する．
どのリクエストも，変更後の一覧を `linkedDictionaries` で返す．`limit` はリンクできる数の上限．
ファイルを読めなかった理由は，辞書ごとの `failure` に入る．リンクそのものは残るので，エラーの応答にはしない．
一覧を変更できなかったとき(同じファイルをリンク済み，上限に達している，パスが長すぎる，など)は `linkedDictionaryFailed` を返す．

- `lastReadAt` は最後に読み込みを試みた時刻(ISO 8601)．読めなかったときも入る．無効にした辞書と，まだ読み込みを試みていない辞書では省略する
- `entryCount` は変換に使っている単語の数．`failure` があるときは，使い続けている前回の単語の数になる(前回の内容を残さない `missing` と，一度も読めていない辞書では 0)
- `readLinkedDictionaries` と `removeLinkedDictionary` はファイルを読まないので，すぐに応答する
- `addLinkedDictionary`・`setLinkedDictionaryEnabled`・`reloadLinkedDictionaries` はファイルを読み終えてから応答する．ファイルのインポートと同じく，設定画面はファイルの待ち時間(`fileTimeout`)で待つ．この 3 つのうち別のリクエストを処理しているあいだと，応答が `fileTimeout` に間に合わないときは，`fileFailed` の `busy` を返す
- ファイルの確認と読み込みは，1 つのファイルにつき `DefaultSettings.linkedDictionaryFileTimeout` で打ち切る(接続できないネットワークドライブなど)．打ち切ったファイルの `failure` は `unreadable` になり，前回の単語を使い続ける．リンクはそのまま残り，次の確認で読み直す
- エンジンの起動直後は，ファイルを読み終えるまで `lastReadAt` が無く `entryCount` が 0 の一覧を返す
