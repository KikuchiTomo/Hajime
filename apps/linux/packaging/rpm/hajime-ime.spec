# Hajime IME の .rpm．tools/linux/package.sh が，作り終えた中身(hajime_root)とバージョン(hajime_version．リリース候補は 0.5.0~rc1 の形で，正式版 0.5.0 より前になる)を渡す．
# ここではビルドせず，中身をそのまま入れる(.deb・Arch のパッケージと同じ実行ファイルを入れるため)
Name:           hajime-ime
Version:        %{hajime_version}
Release:        1
Summary:        Japanese input method Hajime IME (Fcitx 5 and IBus)
License:        MIT AND Apache-2.0 AND CC-BY-SA-4.0 AND OFL-1.1
URL:            https://haji.men/
# 入力の枠組みは Fcitx 5 か IBus．アドオンとエンジンが使うライブラリ(fcitx5-libs・ibus-libs)は，実行ファイルから自動で求められる
Requires:       (fcitx5 or ibus)
# 英単語の綴りの補正に使う(無ければ，その補正だけが効かない)
Recommends:     hunspell
Recommends:     hunspell-en-US
# 手書き入力の認識に使う(無ければ，手書きのウィンドウに案内が出る)
Recommends:     zinnia
Recommends:     zinnia-tomoe-ja
# 候補ウィンドウの日本語の書体．Fedora の標準は可変フォントのほう．それがあるときにもう 1 つ入れると，Hajime IME を削除したときに一緒に消え，
# 開いているアプリの日本語が表示されなくなる
Recommends:     (google-noto-sans-cjk-vf-fonts or google-noto-sans-cjk-fonts)
Recommends:     google-noto-color-emoji-fonts
# 更新の自動の確認(設定でオンにしたときだけ使う．無ければ，その確認だけが動かない)
Recommends:     curl
Recommends:     libnotify

# 同梱の llama.cpp のライブラリは Hajime IME だけが使う．ほかのパッケージに見せず，自分の求めにも数えない
%global __provides_exclude_from ^/usr/lib/hajime-ime/.*$
%global __requires_exclude ^lib(llama|ggml).*$
# 作り終えた実行ファイルをそのまま入れる(配り直しの加工をしない)
%global debug_package %{nil}
%global __strip /bin/true
%global __brp_strip %{nil}
%global __os_install_post %{nil}

%description
Hajime IME is a Japanese input method based on azooKey.
It converts kana to kanji with the neural model Zenzai, corrects typos,
and shows the candidates for each phrase as a branch map.
This package contains the Fcitx 5 addon, the IBus engine, the conversion
engine, the candidate window and the settings app.

%install
mkdir -p %{buildroot}
cp -a %{hajime_root}/. %{buildroot}/

# 同梱のモデルと辞書を確かめて記録し，動いている前の版のエンジンを終わらせる
%post
/usr/lib/hajime-ime/finish-install || :
if [ "$1" -eq 1 ]; then
    /usr/lib/hajime-ime/install-id new || :
    echo "Hajime IME: ログアウトして，再度ログインすると使用できます．"
fi

%postun
if [ "$1" -eq 0 ]; then rm -rf /var/lib/hajime-ime; fi

%files
%ghost /usr/lib/hajime-ime/verification-record.json
%license /usr/share/licenses/hajime-ime/LICENSE
%license /usr/share/licenses/hajime-ime/THIRD_PARTY_NOTICES.md
/usr/lib/hajime-ime
/usr/bin/hajime-ime
/usr/lib64/fcitx5/hajime.so
/usr/share/fcitx5/addon/hajime.conf
/usr/share/fcitx5/inputmethod/hajime.conf
/usr/share/ibus/component/hajime.xml
/usr/share/gnome-shell/extensions/hajime-ime@haji.men
/usr/share/gnome-shell/extensions/hajime-ime-legacy@haji.men
%config(noreplace) /etc/xdg/autostart/hajime-ime-engine.desktop
%config(noreplace) /etc/xdg/autostart/hajime-ime-setup.desktop
/usr/share/applications/hajime-ime-settings.desktop
/usr/share/icons/hicolor/*/apps/hajime-ime.png
