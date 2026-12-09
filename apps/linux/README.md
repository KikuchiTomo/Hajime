# apps/linux

Linux 版の，入力の枠組みの口と配布物の定義を置く．変換は `core/` の `hajime-engine-host` が別のプロセスで行い(ADR 0012)，
候補ウィンドウと設定の画面は Windows と同じ Rust のコード(`apps/windows/crates/candidate-ui`・`settings`)を，描く層だけ差し替えて使う．

| 場所 | 中身 |
|---|---|
| `fcitx5/src` | Fcitx 5 のアドオン(C++)．キーを橋渡しに渡し，返った確定・入力中の文字・候補を Fcitx 5 に出す |
| `fcitx5/bridge` | エンジンと話す Rust の橋渡し(静的ライブラリ)．通信は Windows と同じ `ipc`，入力メニューとキー配列の表は `tsf` を使う |
| `packaging` | 配布物の定義(.deb の control，.rpm の spec，Arch の PKGBUILD，ビルド用の Dockerfile) |
| `gnome-shell` | GNOME の Wayland で，入力位置に候補ウィンドウを出す GNOME Shell の拡張 |
| `icons` | アプリの一覧と入力メソッドの一覧に出すアイコン |

## プロセス

| プロセス | 役割 |
|---|---|
| Fcitx 5 のアドオン(`hajime.so`) | Fcitx 5 のプロセスの中で動く．重い処理を持たない |
| `hajime-engine-host` | core を動かす．アドオンが起動し，ログインしているあいだ 1 つ動く |
| `hajime-candidate-ui` | 候補の一覧・分岐図・案内・モード表示・パレットを描く．エンジンが起動する |
| `hajime-settings` | 設定の画面と初期設定ウィザード |

通信は Unix ドメインソケット(`$XDG_RUNTIME_DIR/haji.men/`)．設定は `$XDG_CONFIG_HOME/haji.men/IME`，学習データは `$XDG_DATA_HOME/haji.men/IME` に置く．

## 候補の出し方

入力欄によって，3 つの出し方を使い分ける．

| 入力欄 | 出し方 |
|---|---|
| 画面の上の位置で入力位置を知らせる入力欄(X11．Wayland のセッションの XWayland のアプリを含む) | 候補ウィンドウ(`hajime-candidate-ui`．Windows と同じ見た目) |
| Wayland の入力欄で，コンポジターが入力メソッドの窓(`zwp_input_method_v2`)を持つとき(KDE Plasma・Sway・Hyprland など．Fcitx 5 だけ) | Fcitx 5 のアドオンが，候補ウィンドウと同じ絵を入力位置の窓に描く(`fcitx5/src/waylandpopup.cpp`・`bridge/src/popup.rs`) |
| GNOME の Wayland の入力欄(IBus．GNOME Shell 42 以降) | IBus のエンジンが描いた候補ウィンドウと同じ絵を，GNOME Shell の拡張が入力位置に貼る(`gnome-shell/`・`ibus/src/shellpopup.cpp`) |
| そのほかの Wayland の入力欄(GNOME Shell の拡張を無効にしたとき，GTK・Qt の口がアプリの側で候補を描くとき) | 入力の枠組みの候補の一覧 |

Wayland では，ほかのアプリの入力位置に自分の窓を置けない．置けるのは入力メソッド(Fcitx 5)が作る入力位置の窓だけなので，アドオンの中で描く．
GNOME のコンポジター(GNOME Shell)は入力メソッドの窓の口を持たず，入力位置に絵を置けるのは GNOME Shell の中だけなので，拡張(`hajime-ime@haji.men`)を入れる．
GNOME Shell 45 で拡張の作りが変わったので，42〜44 には，同じ中身を古い作りに直した拡張(`hajime-ime-legacy@haji.men`．配布物を作るときに `tools/linux/legacy_extension.py` が作る)を入れる．GNOME Shell は自分の版に合うほうだけを動かす．
拡張は絵を貼る場所を決めて，押した位置を知らせるだけで，絵は IBus のエンジンがセッションの D-Bus で渡す(`men.haji.IME.Shell`．絵は貼っているあいだだけ持ち，書き出さない)．
拡張は，IBus のエンジンが GNOME の Wayland で初めて動いたときに 1 度だけ有効にする(パッケージを入れた直後は，GNOME Shell が拡張を見つけるようにログインし直す)．利用者が無効にしたら，そのままにする．
入力位置の窓では，候補の一覧・分岐図・語の意味・案内・モード表示・予測・入力中の読みを出す．
入力中の読み(R-31．設定「入力中の読みを表示」)は，候補ウィンドウ(`hajime-candidate-ui`)では別の窓にして入力位置の行の上に置く．入力位置の窓は 1 つで，置く場所はコンポジター(GNOME では拡張)が決めるので，同じ絵のいちばん上に帯として描き，候補・予測はその下に隙間を空けて置く(読みだけなら帯だけを出す．`candidate-ui` の `popup.rs`)．絵は行の下に出るので，読みの帯も行のすぐ下に出る．帯と候補の窓を合わせた範囲を本体として渡し，帯を押しても何も起きない．出すときと消すときの濃さの動きは出さない．入力の枠組みの候補の一覧に出す入力欄(アドオンの `HAJIME_DISPLAY_CLIENT`)では，読みは出ない．スクリーンリーダー向けの読み上げは，Fcitx 5 が読み上げの口を持たないので，読み上げる文をエンジンを通して候補ウィンドウのプロセス(`hajime-candidate-ui`)に渡して出す．窓は 1 つで，置く場所はコンポジターが決めるので，予測は候補を出していないあいだだけ，入力位置の下に出す(候補ウィンドウは入力中の文字の右に出す)．窓の動き(選んでいる一覧の大きさの変化，あとから届いた候補の重ね変わり，一覧を出した瞬間とモード表示を消すときのフェード，語の意味の吹き出しの移動)は，候補ウィンドウと同じ決まり(`candidate-ui` の `motion.rs`)で出す．動いているあいだは 1 コマごとに絵を描き直す．デスクトップのアニメーション効果がオフなら出さない．外観(ライト・ダーク，コントラストを上げる設定)とアニメーション効果の設定は，IBus のエンジンは GNOME の設定から，Fcitx 5 のアドオンはデスクトップの入り口(xdg-desktop-portal の Settings．`fcitx5/src/appearance.cpp`)から読む．アニメーション効果は，GNOME の `enable-animations` と，KDE の `AnimationDurationFactor`(0 ならオフ)の両方を見る．入り口の無いデスクトップでは既定の外観で描き，動きはいつも出す．語の意味の吹き出しは同じ絵の中に描き，選んでいる候補に付いて滑らせる．パレットと手書きの窓は，どの入力欄でも `hajime-candidate-ui` が出す．

## 確かめる

Swift と Fcitx 5 の開発用ファイルの入った環境(`tools/linux/Dockerfile`)の中で動かす．`tools/linux/dev.sh <コマンド>` が，このリポジトリを見せてコマンドを動かす．

```sh
tools/linux/dev.sh make llama-linux        # Zenzai が使う llama.cpp をビルドする(初めの 1 回)
tools/linux/dev.sh make fetch-models       # Zenzai のモデルと辞書を取得する
tools/linux/dev.sh make test-debug-linux   # core のテスト
tools/linux/dev.sh make test-zenzai-linux  # 本物の Zenzai を使うテスト
tools/linux/dev.sh make e2e-linux          # 仮想の画面で Fcitx 5 から打って，確定までを通しで確かめる
```

Rust は `apps/windows` のワークスペース(候補ウィンドウ・設定の画面)と `fcitx5/bridge` のそれぞれで，`cargo fmt --check`・`cargo clippy --all-targets --locked -- -D warnings`・`cargo test --locked` を通す．
Windows 向けのコードを変えたら `cargo clippy --target x86_64-pc-windows-msvc` も通す．

## 配布物

```sh
make package-linux                      # build/linux-package/dist に .deb・.rpm・Arch 向けの tar と PKGBUILD を作る
make verify-linux DISTRO=ubuntu-22.04   # 配布物を distro のコンテナに入れて，通しの試験を動かす
make verify-wayland-linux               # .deb を Debian 13 に入れて，Wayland(sway)の通しの試験を動かす
make verify-gnome-linux                 # .deb を Ubuntu 24.04 に入れて，GNOME(Wayland．画面の無い GNOME Shell)の通しの試験を動かす
```

いちばん古い glibc と Fcitx 5 を持つ Ubuntu 22.04 でビルドし，同じ実行ファイルを 3 つの配布物に入れる．
確かめている distro は Ubuntu 22.04・24.04，Debian 12，Fedora，Arch Linux(x86_64)．

入れたあとは，Fcitx 5 を入力メソッドの枠組みにして(Ubuntu は `im-config -n fcitx5`)ログインし直し，Fcitx 5 の設定で入力メソッドに「Hajime IME」を足す．
