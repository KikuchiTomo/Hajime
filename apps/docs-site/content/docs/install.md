---
title: インストール
description: Hajime IME のインストール，入力ソースの追加，アンインストールの手順
---

## macOS

macOS 14 以降に対応しています．

1. [最新のリリース](https://github.com/KikuchiTomo/Hajime/releases/latest)から `.pkg` をダウンロードし，インストールします．
2. ログアウトして，再度ログインします．
3. システム設定 > キーボード > 入力ソース の「編集…」で「+」を押し，言語の一覧から「日本語」を選択して「はじめ」を追加します．

入力ソースの一覧とメニューバーでは，Hajime IME は次の名前で表示されます．

| 表示 | 入力モード |
|---|---|
| はじめ | Hajime IME の日本語入力 |
| Hajime | Hajime IME の英字入力 |

### アップデート {#macos-update}

1. 入力メニューか設定の「情報」にある「更新を確認」を選択します．
2. 表示された変更点を確認して「更新する」を押すと，ダウンロードからインストールまで自動で実行されます．途中で管理者パスワードの入力が必要です．
3. ログアウトして再度ログインすると，新しいバージョンに切り替わります．

新しい `.pkg` をインストールして，手動で更新することもできます．

設定の「情報」で「更新を自動で確認」をオンにすると(既定はオフ)，新しいバージョンが出たときに通知で知らせます．通知を選ぶと「更新を確認」と同じ画面が開きます．

### アンインストール {#macos-uninstall}

入力ソースから「はじめ」と「Hajime」を削除してから，`/Library/Input Methods/Hajime.app` を削除します．

## Windows

Windows 10 22H2 以降(64 ビット)に対応しています．インストールには管理者権限が必要です．

1. [最新のリリース](https://github.com/KikuchiTomo/Hajime/releases/latest)から `.msi` をダウンロードし，インストールします．
2. PC を再起動します．
3. 設定 > 時刻と言語 > 言語と地域 で「日本語」の「言語のオプション」を開き，「キーボードの追加」から「Hajime IME」を追加します．

> [!NOTE]
> インストーラーは未署名のため，SmartScreen の警告が表示されます．「詳細情報」から「実行」を選択してください．コード署名は Certum の証明書で行う予定です．詳細は [Code signing policy](../code-signing-policy.md) をご覧ください．

### アップデート {#windows-update}

1. 入力メニューか「Hajime IME の設定」の「情報」にある「更新を確認」を選択します．
2. 表示された変更点を確認して「更新する」を押すと，ダウンロードからインストールまで自動で実行されます．途中でユーザーアカウント制御の確認が表示されます．
3. インストールが終わると，再起動の確認が表示されます．「再起動する」を選択すると，新しいバージョンに切り替わります．「あとで」を選択した場合は，次に PC を再起動したときに切り替わります．

> [!IMPORTANT]
> v0.4.19 以前から更新する場合も，v0.4.20 以降への更新では，この確認が表示されます．

新しい `.msi` をインストールして，手動で更新することもできます．

設定の「情報」で「更新を自動で確認」をオンにすると(既定はオフ)，新しいバージョンが出たときに通知で知らせます．通知を選ぶと「更新を確認」と同じ画面が開きます．

### アンインストール {#windows-uninstall}

設定 > アプリ > インストールされているアプリ で「Hajime IME」を選択して実行します．

### ゲーム内で日本語を入力できない場合 {#ゲームの中で日本語を入力できないとき}

VALORANT や League of Legends など Riot Vanguard を使用するゲームでは，入力モードが「あ」でも英字がそのまま入力され，Hajime IME で日本語を入力できない場合があります．Vanguard は信頼された証明書で署名されていない DLL の読み込みを禁止しており，Hajime IME の DLL が未署名であることが原因です．

ゲーム内で日本語を入力する場合は，Windows キー + Space で Microsoft IME に切り替えてください．

## Linux

次のディストリビューション(x86_64)に対応しています．入力メソッドフレームワークは Fcitx 5 か IBus を使用します．

| ディストリビューション | 配布物 |
|---|---|
| Ubuntu 22.04 以降，Debian 12 以降 | `.deb` |
| Fedora | `.rpm` |
| Arch Linux | `PKGBUILD` |

画面での動作は，Ubuntu 24.04(GNOME・KDE)と 22.04，Debian 12，Fedora 45，Arch Linux(KDE)で確認しています．

1. [最新のリリース](https://github.com/KikuchiTomo/Hajime/releases/latest)から，お使いのディストリビューションの配布物をダウンロードし，インストールします．

   ```sh
   # Ubuntu・Debian
   sudo apt install ./hajime-ime_<バージョン>_amd64.deb
   # Fedora
   sudo dnf install ./hajime-ime-<バージョン>-1.x86_64.rpm
   # Arch Linux(PKGBUILD をダウンロードしたフォルダーで実行します)
   makepkg -si
   ```

   Ubuntu・Debian で，最後に「N: ファイル … がユーザ '_apt' からアクセスできないため…」と表示されることがありますが，インストールは完了しています．

2. ログアウトして，再度ログインします．初回のログイン時に初期設定の画面が表示されます．
3. 初期設定の「入力ソースに追加」を選択します．入力ソースに Hajime IME が追加され，日本語を入力できます．追加できない場合は，次の手順で追加します．
   - Fcitx 5: 「Fcitx 5 の設定」の入力メソッドの一覧に「Hajime IME」を追加します．Fcitx 5 を入力メソッドフレームワークとして使用していない場合は，先に切り替えてください(Ubuntu では `sudo apt install fcitx5` と `im-config -n fcitx5` を実行して，再度ログインします)．
   - IBus(GNOME): 設定 > キーボード > 入力ソース の「+」から「日本語」を選択し，「日本語(Hajime IME)」を追加します．
4. 入力ソースが複数ある場合は，切り替えのキーで Hajime IME を選択します．GNOME の既定は Super + Space，Fcitx 5 の既定は Ctrl + Space です．

設定画面は，アプリの一覧の「Hajime IME の設定」か，入力メニューの「設定を開く…」から開けます．

### 候補ウィンドウの表示 {#linux-candidate-window}

macOS・Windows と同じ候補ウィンドウは，次の環境で表示されます．

- X11 のアプリ(Wayland セッションで XWayland を使用するアプリを含む)
- Wayland のアプリ(Fcitx 5 を使用し，Sway・Hyprland など，入力メソッドのウィンドウに対応したデスクトップ環境の場合)
- GNOME の Wayland セッションのアプリ(IBus を使用する場合)

GNOME の Wayland セッションでは，Hajime IME に同梱の GNOME Shell 拡張機能「Hajime IME」が候補ウィンドウを表示します．拡張機能は，インストール後にログインし直して Hajime IME を使い始めると，自動的に有効になります．無効にした場合は，「拡張機能」アプリから再度有効にできます．

上記以外の Wayland のアプリ(KDE Plasma など)では，Fcitx 5 や IBus の標準の候補一覧に表示されます．

### 英単語の補正と手書き入力 {#linux-optional}

次の機能は，ディストリビューションのパッケージを使用します．インストールされていない場合は，その機能だけが動作しません．

| 機能 | 必要なパッケージ(Ubuntu・Debian の例) |
|---|---|
| 英単語のつづりの自動補正 | `hunspell-en-us` |
| 手書き入力の認識 | `libzinnia0`，`tegaki-zinnia-japanese` |

### アップデート {#linux-update}

新しいバージョンの配布物を，インストールと同じ手順でインストールします．設定の「情報」にある「更新を確認」から，最新のリリースのページを開けます．

設定の「情報」で「更新を自動で確認」をオンにすると(既定はオフ)，新しいバージョンが出たときに通知で知らせます．通知を選ぶと「更新を確認」と同じ画面が開きます．

### アンインストール {#linux-uninstall}

入力メソッドの一覧から「Hajime IME」を削除してから，パッケージを削除します．

```sh
# Ubuntu・Debian
sudo apt remove hajime-ime
# Fedora
sudo dnf remove hajime-ime
# Arch Linux
sudo pacman -R hajime-ime-bin
```
