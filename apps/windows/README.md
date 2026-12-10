# apps/windows

Windows の TSF テキストサービス(Rust の DLL)・候補ウィンドウ・インストーラーを置く Cargo のワークスペース．
変換は `core/` の `hajime-engine-host` が別プロセスで行う(ADR 0003)．crate の分け方は `.claude/skills/hajime-windows/SKILL.md` を参照．

| crate | 中身 |
|---|---|
| `crates/ipc` | エンジンとのメッセージ(`protocol/schema.json` から生成)，そのフレーミング，名前付きパイプの接続 |
| `crates/tsf` | TSF テキストサービスの DLL(`hajime_tsf.dll`)．キーをエンジンに送り，返ってきた操作を入力欄に反映する |

## ビルドとテスト

Rust のバージョンは `rust-toolchain.toml` で固定している．

```sh
cd apps/windows
cargo fmt --check
cargo clippy --all-targets --locked -- -D warnings
cargo test --locked
```

次のコードは OS に依存しないので，macOS でもテストできる．

- `crates/ipc`
- `crates/tsf` のキーのマッピング(`key`)，処理するキーの判定(`filter`)，下線の区間(`plan`)

COM の部分(`crates/tsf/src/com`)は Windows でだけビルドする．
GitHub Actions の `windows` ワークフローは，DLL がエクスポートする関数が `DllGetClassObject`・`DllCanUnloadNow`・`DllRegisterServer`・`DllUnregisterServer` だけであることも確認する．
