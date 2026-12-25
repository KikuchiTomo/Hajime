# apps/windows

Windows の TSF テキストサービス(Rust の DLL)・候補ウィンドウ・インストーラーを置く Cargo のワークスペース．
変換は `core/` の `hajime-engine-host` が別プロセスで行う(ADR 0003)．配布物では `app\<版>\hajime-engine.exe`，候補ウィンドウは `hajime-candidates.exe` という名前で置く(`tools/windows/stage.ps1`)．crate の分け方は `.claude/skills/hajime-windows/SKILL.md` を参照．

| crate | 中身 |
|---|---|
| `crates/ipc` | エンジンとのメッセージ(`protocol/schema.json` から生成)，そのメッセージの区切り方，名前付きパイプの接続 |
| `crates/tsf` | TSF テキストサービスの DLL(`hajime_tsf.dll`)．キーをエンジンに送り，返ってきた操作を入力欄に反映する |
| `crates/command` | コマンド `hajime-ime` の入り口(R-40)．`bin\` に置いて PATH に入れ，同じ版の `app\<版>\hajime-ime.exe`(`core/` の `hajime-ime`)を動かす |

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
- `crates/tsf` のキーの対応づけ(`key`)，処理するキーの判定(`filter`)，下線の区間(`plan`)

COM の部分(`crates/tsf/src/com`)は Windows でだけビルドする．
GitHub Actions の `windows` ワークフローは，DLL が公開する関数が `DllGetClassObject`・`DllCanUnloadNow`・`DllRegisterServer`・`DllUnregisterServer` だけであることも確認する．
