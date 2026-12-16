---
name: hajime-windows
description: Hajime IME の Windows 版(apps/windows の Rust の Cargo ワークスペース．TSF テキストサービスの DLL，候補ウィンドウ，インストーラー，hajime-engine-host との名前付きパイプの通信)を書く・直す・レビューするときの決まり．COM，unsafe，panic の扱い，スレッド，TSF の composition，InputScope を含む．.rs ファイル，Cargo.toml，TSF，COM，Win32，名前付きパイプ，Windows のインストーラーに触れるときは必ず使う．Use whenever working on Windows, Rust, TSF or COM code in this repository.
---

# Windows 版の決まり

構成は `docs/dev/adr/0003-windows-out-of-process-engine.md`，通信の安全は `docs/dev/SECURITY-MODEL.md` を先に読む．判断は core(Swift)にあり，Windows 側はキーの受け渡しと `ClientAction` の反映だけを行う．

## crate の分け方

```
apps/windows/
├── Cargo.toml          ワークスペース．依存の版はここで揃える
├── crates/
│   ├── tsf/            TSF テキストサービスの DLL(cdylib)．入力先のアプリに読み込まれる
│   ├── ipc/            名前付きパイプの接続とメッセージ(protocol/ から生成した型)
│   ├── candidate-ui/   候補ウィンドウのプロセス(Direct2D と DirectWrite)
│   ├── tokens/         design/tokens から生成した色と寸法
│   └── launcher/       ログオン時に engine-host と candidate-ui を立ち上げる
└── installer/          WiX の定義
```

`tsf` は `ipc` と `tokens` 以外に依存しない．入力先のアプリに読み込まれるコードを小さく保つため．

候補ウィンドウ(`candidate-ui`)は Linux 版でも使う(ADR 0012)．配置・色・アニメーション(`scene`・`app/mod.rs`)は OS によらず，ウィンドウと描画の部分だけを OS ごとのモジュールで差し替える(Windows は `app/window.rs`・`app/render.rs`，Linux は `app/linux/`)．Linux の GTK 3・cairo・pango の C の関数は `crates/linux-ui` から呼ぶ．この crate は全体が OS の API のラッパーで，`unsafe` はこの中(`sys` と，それを包む型のモジュール)に置き，ほかの crate には安全な型だけを見せる．Windows 向けのコードを変えたら `cargo clippy --target x86_64-pc-windows-msvc`，Linux 向けは `tools/linux/dev.sh` の中で確かめる．

設定の画面(`settings`)も Linux 版で使う．ページ・配置・部品の状態と，ウィンドウの手続き(`app/window.rs`・`app/wizard.rs`．Win32 のメッセージの形で書いてある)は OS によらず，OS の呼び出しだけを差し替える．Windows は `app/ffi/`，Linux は `app/linux/`(`ffi` の名前で読み込む)で，同じ名前のモジュールと関数を置く．ウィンドウの手続きが使う型とメッセージの番号は `ffi::os` から読み，`windows` の crate を直接は使わない．Linux では `app/linux/win32.rs` が GTK の合図を Win32 のメッセージにして同じ手続きに渡し，`app/linux/draw.rs` が cairo と pango で描く．絵の書体(Segoe Fluent Icons)は Linux に無いので，同じ番号の字を `app/linux/icons.rs` の線画で描く(字を足したら線画も足す)．`app/linux/` のモジュールにも `#![forbid(unsafe_code)]` を置く．

## TSF の DLL

- 公開する COM のオブジェクトは `ITfTextInputProcessorEx`，`ITfKeyEventSink`，`ITfThreadMgrEventSink`，`ITfCompositionSink`，`ITfDisplayAttributeProvider`
- メソッドの実装はすべて `com::guard(|| { ... })` で包み，panic を `E_FAIL` にする(`references/com-patterns.md`)
- `OnTestKeyDown` は IME が処理するかどうかだけを素早く返す．ここでエンジンと通信しない．判断に要る状態(変換中か，入力方式)は DLL の中に写しを持つ
- エンジンとの通信には時間の上限(既定 50ms)を設け，超えたら読みのまま返して後から結果を反映する
- InputScope がパスワードのときは composition を始めない
- 入力先の文脈が無いとき，文脈の `GUID_COMPARTMENT_KEYBOARD_DISABLED` か `GUID_COMPARTMENT_EMPTYCONTEXT` が 0 でないときはキーを受け取らない．ゲームは遊んでいるあいだこれで IME を切る
- `OnTestKeyDown` と `OnKeyDown` の答えを揃える．`OnTestKeyDown` で受け取ると答えたキーを `OnKeyDown` で受け取らないと，アプリにキーが届かないことがある
- 入力先が組み立てを断ったら(`refusal`)，エンジンに組み立てをやめさせ，注目が動くまでその入力先のキーをアプリに渡す．エンジンだけが組み立て中のまま，すべてのキーを受け取り続けないようにする
- 組み立てを始める前に `BeginUIElement` でウィンドウを出してよいかを尋ね(`ui_element`)，断られたら候補の文字をアプリに渡して，候補ウィンドウを出さない
- 書き込みは `ITfEditSession` の中だけ．`RequestEditSession` は `TF_ES_READWRITE | TF_ES_ASYNCDONTCARE`

## unsafe

- `unsafe` は `com` と `ffi` のモジュールの中だけに書く．それ以外のモジュールの先頭には `#![forbid(unsafe_code)]` を置く
- ブロックごとに `// SAFETY:` で，守られている不変条件を書く
- 生のポインタを構造体のフィールドに持たない．windows クレートの COM の型(`ITfContext` など)で持つ

## エラーと panic

- ライブラリの crate は `thiserror` でエラー型を作る．`anyhow` は `launcher` と開発用のツールだけ
- `unwrap` と `expect` は `#[cfg(test)]` の中だけ．Clippy の `unwrap_used` と `expect_used` を deny にする
- ログは `tracing`．入力の中身を持つ型の `Debug` は中身を伏せる

## 検査

- `cargo fmt --check`，`cargo clippy --all-targets -- -D warnings`，`cargo test --locked`
- `cargo deny check`(ライセンスと脆弱性)
- DLL の公開シンボルが `DllGetClassObject`，`DllCanUnloadNow`，`DllRegisterServer`，`DllUnregisterServer` だけであることを CI で確かめる

## azooKey-Windows を読むとき

`../upstream/azooKey-Windows/crates/client/` が TSF の実装．gRPC(tonic)を使っているが，このプロジェクトでは DLL を小さくするために `protocol/` の軽い形式にする．構成の参考にとどめ，コードを持ち込むときは `hajime-upstream-port` スキルに従う．
