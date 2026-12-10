# コントリビューションガイド

Hajime IME への Issue と Pull Request を歓迎します．

## 最初に読むドキュメント

| ドキュメント | 内容 |
|---|---|
| [docs/specs/REQUIREMENTS.md](docs/specs/REQUIREMENTS.md) | 要件と受け入れ条件 |
| [apps/linux/README.md](apps/linux/README.md) | Linux 版の構成とビルド |
| [apps/windows/README.md](apps/windows/README.md) | Windows 版の構成とビルド |
| [protocol/README.md](protocol/README.md) | エンジンとフロントエンドの通信 |
| `.claude/skills/hajime-*/SKILL.md` | アーキテクチャ，セキュリティ，Swift，Rust，デザイン，ドキュメントのルール |

## 開発の流れ

1. Issue を作成して，変更の内容を相談します．小さな修正では省略できます．
2. ブランチを作成します．名前は `<種類>/<内容>` の形式です．例: `feat/yen-key-policy`
3. 変更したら `make check` と `make test` を実行します．
4. ユーザーに見える変更は [CHANGELOG.md](CHANGELOG.md) に追記します．
5. PR を作成し，テンプレートに沿って説明を書いて `type:` ラベルを付けます．
6. CI が通ったらスカッシュマージします．

main には直接 push できません．

## PR のタイトル

スカッシュマージでは，PR のタイトルがそのまま main のコミットメッセージになります．Conventional Commits の形式で，スコープを付けて日本語 1 行で書いてください．形式が違うと CI の `pr-title` が失敗します．

```
feat(core): ¥ キーに割り当てる文字をプロファイルごとに決める
fix(macos): ターミナルで候補ウィンドウが入力位置からずれる
docs(repo): コントリビューションガイドを書き直す
```

- 種類: `feat`，`fix`，`docs`，`refactor`，`perf`，`test`，`build`，`ci`，`chore`，`revert`
- スコープ: `core`，`macos`，`windows`，`linux`，`protocol`，`design`，`docs`，`adr`，`skills`，`ci`，`repo`，`deps`

PR 内のコミットは main に残りません．同じ形式で書くとレビューしやすくなります．

## CHANGELOG

「未リリース」のセクションに 1 行で追記します．この内容がリリースノートと，アプリの「更新を確認」に表示されます．

- 「追加」「変更」「修正」の見出しに分けます．
- 1 つの OS だけの変更には，行頭に `macOS:`，`Windows:`，`Linux:` を付けます．
- 句読点は「，」「．」を使い，行末にも「．」を付けます．
- PR 番号は書きません．GitHub のリリースノートにマージした PR の一覧が付きます．

リリース時には `tools/release/bump_version.sh` が「未リリース」を新しいバージョンのセクションに移します．リリースの PR では，CI がかな漢字変換の正解率を前のリリースと比較してコメントします．同じ表は `make release-metrics` でも作成できます．

## ローカルで動かす

Zenzai を使う場合は，先に `make fetch-models` でモデルをダウンロードします．サイズは約 70MB で，リポジトリの外の `../models/` に保存されます．モデルがなくてもビルドでき，Zenzai なしで動作します．このとき，Zenzai を使うテストはスキップされます．

### macOS

| コマンド | 用途 |
|---|---|
| `make try` | インストールせずに，ターミナルで変換結果を確認する |
| `make dev-macos` | 開発版をインストールして，実際のアプリで試す |
| `make install-macos` | リリース版と同じものをインストールする |

開発版は Hajime IME Dev という別の入力ソースです．バンドル ID，学習データ，設定がリリース版と分かれているため，両方を同時に使えます．メニューバーのアイコンは点線の枠で表示されます．

- インストール先は `/Library/Input Methods` です．管理者パスワードが必要です．
- 初回だけ，ログアウトしてログインし直し，システム設定 > キーボード > 入力ソースから追加します．
- 2 回目以降は `make dev-macos` を実行するだけで更新できます．
- アンインストールは `make uninstall-dev-macos` です．`PURGE=--purge` を付けると学習データと設定も削除します．

### Linux と Windows

Linux は Docker のコンテナでビルドとテストを行います．手順は [apps/linux/README.md](apps/linux/README.md) にあります．Windows は [apps/windows/README.md](apps/windows/README.md) を参照してください．

### macOS のコード署名

署名には，インストール済みのバージョンと同じチームの証明書を使います．macOS はアプリのコンテナ `~/Library/Containers/<バンドル ID>` を，最初に作成したアプリの署名チームに関連付けます．別のチームで署名したバージョンをインストールすると，起動の途中で停止して入力できなくなります．

`make dev-macos` と `make install-macos` は，次のルールで証明書を選びます．

| 状態 | 動作 |
|---|---|
| インストール済みのバージョンが証明書で署名されている | 同じチームの証明書を使う．キーチェーンになければ中止する |
| アプリは削除済みで，コンテナだけ残っている | コンテナを作成した署名がわからないため中止する |
| アドホック署名のバージョンとコンテナがある | 中止する．アドホック署名のまま更新するには `HAJIME_SIGN_IDENTITY=-` を付ける |
| 未インストールでコンテナもない | Apple Development の最初の証明書を使う．証明書がなければアドホック署名になり，入力ソースとして選択できないことがある |

証明書を指定するには `HAJIME_SIGN_IDENTITY="Apple Development: 名前 (ID)" make dev-macos` のように実行します．使用できる証明書は `security find-identity -v -p codesigning` で確認できます．

起動しなくなった場合は，アプリをアンインストールし，Finder でコンテナを削除してからインストールし直します．学習データと設定は失われます．

### UI の確認

Debug ビルドの Hajime Debug は `apps/macos/build/Build/Products/Debug/` に出力されます．開発版とはバンドル ID が異なるため，開発版のデータには影響しません．

- `--render-snapshots` を付けて起動すると，候補ウィンドウと設定画面のスクリーンショットを書き出します．`design/mockups/` の画像はこの方法で作成しています．
- `python3 -I tools/macos/check_settings_ui.py` は，設定画面のすべてのコントロールを操作して，設定ファイルへの反映，範囲の上限と下限，有効と無効の切り替え，「既定に戻す」を表にまとめます．実行前に設定をバックアップし，終了後に復元します．ターミナルにアクセシビリティの許可が必要です．CI では実行しません．

### 設定項目の追加

設定項目を追加するときは，macOS と，Windows と Linux で共通の設定画面の両方にコントロールを配置し，core のテストで値を変えたときの動作を確認します．コントロールかテストが不足している項目は，`make check` の `tools/check/check_settings_fields.py` が検出します．

### 以前の開発版からの移行

開発版のバンドル ID は 2026-10-26 に `men.haji.inputmethod.dev` から `men.haji.inputmethod.develop` に変わりました．以前の開発版を使っていた場合は，入力ソースから Hajime Dev を削除して追加し直してください．`~/Library/Containers/men.haji.inputmethod.dev` は不要なので削除できます．

## Claude Code

`.claude/skills/` にこのリポジトリ用のスキルがあり，`CLAUDE.md` の表に従って使われます．スキルを変更するときは `skill-creator` を使い，`python3 -I tools/check/check_skills.py` を実行してください．

`skill-creator`，`frontend-design`，`webapp-testing` は [anthropics/skills](https://github.com/anthropics/skills) から取り込んだもので，ライセンスは Apache License 2.0 です．各ディレクトリの `LICENSE.txt` に記載しています．
