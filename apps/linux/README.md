# apps/linux

Linux 版の，インプットメソッドフレームワーク向けのフロントエンドとパッケージの定義を置く．以降，インプットメソッドフレームワークは IM フレームワークと書く．
変換は `core/` の `hajime-engine-host` が別プロセスで行う(ADR 0012)．
候補ウィンドウと設定画面は Windows と同じ Rust のコード(`apps/windows/crates/candidate-ui`・`settings`)を使い，描画レイヤーだけを差し替える．

| 場所 | 中身 |
|---|---|
| `fcitx5/src` | Fcitx 5 のアドオン(C++)．キーをブリッジに渡し，返ってきた確定文字列・入力中の文字・候補を Fcitx 5 に出力する |
| `fcitx5/bridge` | エンジンと通信する Rust のブリッジ(静的ライブラリ)．通信には Windows と同じ `ipc` を，入力メニューとキー配列の表には `tsf` を使う |
| `packaging` | パッケージの定義(.deb の control，.rpm の spec，Arch の PKGBUILD，ビルド用の Dockerfile) |
| `gnome-shell` | GNOME の Wayland で，入力位置に候補ウィンドウを表示する GNOME Shell 拡張 |
| `icons` | アプリ一覧とインプットメソッド一覧に表示するアイコン |

## プロセス

| プロセス | 役割 |
|---|---|
| Fcitx 5 のアドオン(`hajime.so`) | Fcitx 5 のプロセス内で動く．重い処理は持たない |
| `hajime-engine-host` | core を動かす．アドオンが起動し，ログイン中に 1 つ動く |
| `hajime-candidate-ui` | 候補の一覧・分岐図・案内・モード表示・パレットを描画する．エンジンが起動する |
| `hajime-settings` | 設定画面と初期設定ウィザード |
| `hajime-ime` | ほかのプログラムから操作するコマンド(R-40)．エンジンに頼んで終わる．`/usr/bin/hajime-ime` からリンクする |

通信には Unix ドメインソケット(`$XDG_RUNTIME_DIR/haji.men/`)を使う．設定は `$XDG_CONFIG_HOME/haji.men/IME`，学習データは `$XDG_DATA_HOME/haji.men/IME` に保存する．

## 候補の表示方法

入力欄によって表示方法を使い分ける．

| 入力欄 | 表示方法 |
|---|---|
| 画面上の座標で入力位置を通知する入力欄(X11．Wayland セッションの XWayland アプリを含む) | 候補ウィンドウ(`hajime-candidate-ui`．Windows と同じ見た目) |
| Wayland の入力欄で，コンポジターが `zwp_input_method_v2` のポップアップに対応しているとき(Sway・Hyprland など．Fcitx 5 のみ．KDE Plasma 5.27 は Fcitx 5 と `zwp_input_method_v1` で話すので，IM フレームワークの候補の一覧になる) | Fcitx 5 のアドオンが，候補ウィンドウと同じ内容を入力位置のポップアップに描画する(`fcitx5/src/waylandpopup.cpp`・`bridge/src/popup.rs`) |
| GNOME の Wayland の入力欄(IBus．GNOME Shell 42 以降) | IBus のエンジンが候補ウィンドウと同じ内容を描画し，その画像を GNOME Shell 拡張が入力位置に表示する(`gnome-shell/`・`ibus/src/shellpopup.cpp`) |
| そのほかの Wayland の入力欄(GNOME Shell 拡張を無効にしたとき，GTK・Qt の IM モジュールがアプリ側で候補を描画するとき) | IM フレームワークが表示する候補の一覧 |

### Wayland での制約

Wayland では，ほかのアプリの入力位置に自前のウィンドウを配置できない．
配置できるのはインプットメソッド(Fcitx 5)が作る入力位置のポップアップだけなので，アドオンの中で描画する．

GNOME のコンポジターである GNOME Shell は，インプットメソッド用のポップアップのプロトコルを持たない．
入力位置に画像を表示できるのは GNOME Shell の内部だけなので，拡張 `hajime-ime@haji.men` をインストールする．

### GNOME Shell 拡張

- GNOME Shell 45 で拡張の形式が変わったため，42〜44 には同じ内容を古い形式に書き換えた拡張 `hajime-ime-legacy@haji.men` をインストールする．この拡張は，パッケージの作成時に `tools/linux/legacy_extension.py` が生成する．GNOME Shell は自分のバージョンに合うほうだけを動かす
- 拡張が行うのは，画像を表示する位置の決定と，押された位置の通知だけである．画像は IBus のエンジンがセッションの D-Bus(`men.haji.IME.Shell`)で渡す．拡張は画像を表示中だけ保持し，保存しない
- 拡張は，IBus のエンジンが GNOME の Wayland で初めて動いたときに 1 度だけ有効にする．利用者が無効にした場合は，そのままにする
- パッケージのインストール直後は，GNOME Shell に拡張を認識させるためにログインし直す

### 入力位置のポップアップに表示するもの

入力位置のポップアップには，候補の一覧・分岐図・語の意味・案内・モード表示・予測・入力中の読みを表示する．
パレットと手書きのウィンドウは，どの入力欄でも `hajime-candidate-ui` が表示する．

ポップアップは 1 つで，位置はコンポジター(GNOME では拡張)が決める．このため，次の点が候補ウィンドウと異なる．

- 入力中の読み(R-31．設定「入力中の読みを表示」)は，候補ウィンドウでは別のウィンドウにして入力位置の行の上に配置する．ポップアップでは同じ画像の最上部に帯として描画し，候補と予測はその下に間隔を空けて配置する．読みだけのときは帯だけを表示する(`candidate-ui` の `popup.rs`)
- ポップアップは行の下に表示されるので，読みの帯も行のすぐ下になる
- 帯と候補の部分を合わせた範囲を本体として渡す．帯を押しても何も起きない
- 読みの表示と非表示を切り替えるときの，不透明度のアニメーションは行わない
- 予測は，候補を表示していないあいだだけ入力位置の下に表示する．候補ウィンドウでは入力中の文字の右に表示する
- 語の意味の吹き出しは同じ画像の中に描画し，選択中の候補に合わせてスライドさせる

IM フレームワークの候補の一覧を使う入力欄(アドオンの `HAJIME_DISPLAY_CLIENT`)では，読みを表示しない．

Fcitx 5 にはスクリーンリーダー向けの API がない．読み上げる文は，エンジンを経由して `hajime-candidate-ui` のプロセスに渡し，そこから出力する．

### アニメーションと外観

ポップアップのアニメーションは，候補ウィンドウと同じ決まり(`candidate-ui` の `motion.rs`)に従う．対象は次の 4 つ．

- 選択中の一覧のサイズ変化
- あとから届いた候補へのクロスフェード
- 一覧を表示した瞬間と，モード表示を消すときのフェード
- 語の意味の吹き出しの移動

アニメーション中は 1 フレームごとに再描画する．デスクトップのアニメーション効果がオフなら行わない．

外観(ライト・ダーク，ハイコントラスト)とアニメーション効果の設定は，IBus のエンジンは GNOME の設定から読む．Fcitx 5 のアドオンは xdg-desktop-portal の Settings ポータルから読む(`fcitx5/src/appearance.cpp`)．
アニメーション効果は，GNOME の `enable-animations` と KDE の `AnimationDurationFactor` の両方を参照し，後者は 0 ならオフとして扱う．
ポータルのないデスクトップでは既定の外観で描画し，アニメーションは常に行う．

## ビルドとテスト

Swift と Fcitx 5 の開発用ファイルを含む環境(`tools/linux/Dockerfile`)の中で実行する．`tools/linux/dev.sh <コマンド>` は，このリポジトリをマウントしたコンテナでコマンドを実行する．

```sh
tools/linux/dev.sh make llama-linux        # Zenzai が使う llama.cpp をビルドする(初回のみ)
tools/linux/dev.sh make fetch-models       # Zenzai のモデルと辞書を取得する
tools/linux/dev.sh make test-debug-linux   # core のテスト
tools/linux/dev.sh make test-zenzai-linux  # 本物の Zenzai を使うテスト
tools/linux/dev.sh make e2e-linux          # 仮想ディスプレイ上で Fcitx 5 からキーを入力し，確定までの E2E テストを実行する
```

Rust は `apps/windows` のワークスペース(候補ウィンドウ・設定画面)と `fcitx5/bridge` のそれぞれで，`cargo fmt --check`・`cargo clippy --all-targets --locked -- -D warnings`・`cargo test --locked` を通す．
Windows 向けのコードを変更したら `cargo clippy --target x86_64-pc-windows-msvc` も通す．

## パッケージ

```sh
make package-linux                      # build/linux-package/dist に .deb・.rpm・Arch 向けの tar と PKGBUILD を作成する
make verify-linux DISTRO=ubuntu-22.04   # パッケージをディストリビューションのコンテナにインストールし，E2E テストを実行する
make verify-wayland-linux               # .deb を Debian 13 にインストールし，Wayland(sway)の E2E テストを実行する
make verify-gnome-linux                 # .deb を Ubuntu 24.04 にインストールし，GNOME(Wayland．ヘッドレスの GNOME Shell)の E2E テストを実行する
```

glibc と Fcitx 5 のバージョンが最も古い Ubuntu 22.04 でビルドし，同じ実行ファイルを 3 種類のパッケージに入れる．
テスト対象のディストリビューションは Ubuntu 22.04・24.04，Debian 12，Fedora，Arch Linux(x86_64)．

インストール後は，Fcitx 5 を IM フレームワークに設定して(Ubuntu では `im-config -n fcitx5`)ログインし直し，Fcitx 5 の設定でインプットメソッドに「Hajime IME」を追加する．
