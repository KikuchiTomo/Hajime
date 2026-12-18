# パッケージマネージャーへの登録(依頼 13-9)

Hajime IME を Homebrew(cask)・winget・Scoop・AUR から入れられるようにするための，マニフェストと手順．
このリポジトリの中だけで完結するものを置く．登録先への PR・push・アカウントやリポジトリの作成は，利用者が確かめてから人が行う．

## 今の配布物

GitHub Releases(`KikuchiTomo/Hajime`)に，リリースのタグ `vX.Y.Z` ごとに置く(`.github/workflows/release.yml`・`tools/release/publish.sh`)．

| OS | ファイル | 署名 | 備考 |
|---|---|---|---|
| macOS | `Hajime-IME-X.Y.Z.pkg` | Developer ID の署名と公証(リリースでは必須．`require-signing: true`)．Secrets が無いとリリースが止まる | 入れ先は `/Library/Input Methods`．入れたあとにログアウトが要る．識別子 `men.haji.inputmethod.Hajime` |
| Windows | `Hajime-IME-X.Y.Z.msi`(約 320 MB) | Certum での署名は，リポジトリの変数 `WINDOWS_CODE_SIGNING=certum` のときだけ．既定は署名なし | WiX 製．perMachine．TSF の DLL を登録する．画面なしの入れ方(`/qn`)では再起動せず，終了コード 3010 を返す．UpgradeCode は `08481E5D-EF2E-4129-9B02-0DB3228DF9D5` |
| Linux | `.deb`・`.rpm`・`hajime-ime-X.Y.Z-linux-x86_64.tar.zst`・`PKGBUILD` | なし | tar と `PKGBUILD` は #619 で追加．最新のリリース v0.4.4 にはまだ無い(次のリリースから) |
| 共通 | `SHA256SUMS.txt` | なし | `.pkg`・`.msi`・`.deb`・`.rpm`・`.tar.zst` の SHA-256 |

同じ配布物を `https://haji.men/download/` にも置く(Cloudflare R2)．登録先には GitHub Releases の URL を使う．

## このリポジトリに置いたもの

| 場所 | 内容 |
|---|---|
| `tools/release/package-managers/templates/` | Homebrew の cask(`homebrew/`)，winget の 4 ファイル(`winget/`)，Scoop のマニフェスト(`scoop/`)のひな形．AUR は既存の `apps/linux/packaging/arch/PKGBUILD.in` を使う |
| `tools/release/package-managers/render.sh` | 版と `SHA256SUMS.txt` から，上のひな形を埋めて出力の場所に書く．通信しない |
| `.github/workflows/package-managers.yml` | 手で動かすだけ(`workflow_dispatch`)．公開済みのリリースの `SHA256SUMS.txt` からマニフェストを作り，Artifact に置く．どこへも送らない．`release.yml` からは呼ばない |

使い方:

```sh
gh release download vX.Y.Z -p SHA256SUMS.txt -D sums
tools/release/package-managers/render.sh X.Y.Z sums out --product-code '{<その版の .msi の ProductCode>}' --release-date YYYY-MM-DD
```

- 配布物が `SHA256SUMS.txt` に無い登録先は作らずに知らせる(v0.4.4 は Linux の tar が無いので AUR は作られない)
- `.SRCINFO` は `makepkg --printsrcinfo` で作る．Arch Linux でないと作れないので，`makepkg` が無いときは作らずに知らせる
- `ProductCode` は版ごとに変わる(WiX が作る)．`wingetcreate update` は `.msi` から読む．手で出すときは，Windows の PowerShell で Windows Installer の COM(`WindowsInstaller.Installer`)を使うか，`.msi` を入れたあとの `HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall` のキー名を見る

## 登録先の条件と，今の配布物の合わない点

公式の文書(Homebrew Docs，Microsoft Learn と winget-pkgs，Scoop の wiki，Arch の man ページ)で確かめた条件と，確かめられなかったものを分ける．

| # | 登録先 | 点 | 状態 |
|---|---|---|---|
| 1 | Homebrew 公式(homebrew/cask) | 目立つことの基準は，GitHub の星 75・fork 30・watcher 30 のどれか．本人が出すときは 225・90・90．今の星は 4．公式への登録は今は通らない見込み | 確認済み(Package Acceptance Policy) |
| 2 | Homebrew | 自分のタップなら基準は無い．ただし公式でないタップは，使う側が信頼を求められる(`brew trust`)と文書にある | 確認済み(How to Create and Maintain a Tap) |
| 3 | Homebrew | Gatekeeper の検査に通ること．.pkg は署名と公証をリリースで必須にしているので条件を満たす見込み．実際のリリースの .pkg で `spctl --assess --type install` が通るかは，Linux では確かめられなかった | 未確認 |
| 4 | Homebrew | `pkg` を使う cask は `uninstall` が必須．公式では `zap` も必須．ひな形に入れた．`zap` の消す先(コンテナ)は macOS での確認が要る | ひな形に反映済み・Mac で未確認 |
| 5 | winget | 署名は文書では必須とされていない．ただし，インストーラーを複数のウイルス対策ソフトで走らせて警告なしに入ることを求める．署名のない 320 MB の .msi は，検知されると通らない可能性がある | 条件は確認済み・結果は出してみないと分からない |
| 6 | winget | 画面なしで入ること(.msi は条件を満たす)．管理者と非管理者の両方で入って消えること．.msi は perMachine なので，非管理者で入れるときは昇格を求める．この条件を審査がどう見るかは未確認 | 一部未確認 |
| 7 | winget | `InstallerUrl` は発行元の配布場所で，リダイレクトでないこと．GitHub Releases の URL は，審査の自動検査が `Validation-Indirect-URL` を付けないか未確認(GitHub Releases の URL は多くのパッケージが使っている) | 一部未確認 |
| 8 | winget | `PackageName`・`Publisher` は「アプリと機能」の表示と合わせる．ひな形は `PackageName` を `Hajime IME`，`Publisher` を .msi の Manufacturer と同じ `haji.men` にした | ひな形に反映済み |
| 9 | winget | 画面なしで入れたあと再起動が要る(終了コード 3010)．winget が 3010 をどう扱うかは文書で確かめられなかった | 未確認．サンドボックスで試す |
| 10 | Scoop 公式(Extras) | 取り込みの条件の文書を読めなかった(Main の基準のページしか取れなかった)．Scoop は利用者の権限で入れて，システムを変えない作りを前提にしている．.msi で TSF の DLL をシステムに登録する Hajime IME は合わない可能性が高い | 条件は未確認 |
| 11 | Scoop | .msi を `installer.script` で `msiexec` に渡す作りにした．Scoop が .msi を自動で展開してしまわないか，`-Verb RunAs` の昇格が Scoop の中から通るか，`uninstaller` で同じ .msi を使えるかは，Windows で試していない | 未確認．Windows で試す |
| 12 | AUR | Arch の Wiki の AUR の提出の決まりは，自動の取得を拒否された(Anubis)ので読んでいない．次は一般に知られた手順で，公式の文書で確かめていない | 未確認 |
| 13 | AUR | v0.4.4 には Linux の tar が無い．AUR の `PKGBUILD` は tar を取りに行くので，Linux の配布物を載せた最初のリリースまで作れない | 確認済み |
| 14 | AUR | `hajime` を名前に持つパッケージは AUR に無かった(RPC で検索した)．`hajime-ime-bin` は空いている | 確認済み(2026-12-18) |
| 15 | 全部 | .msi が約 320 MB・.pkg が約 310 MB と大きい(Zenzai のモデルを同梱している)．サイズの上限は，調べた範囲の文書に載っていなかった | 上限は未確認 |

## 利用者に決めてもらうこと

1. 登録先ごとに出すか．見込みは下の表
2. winget のパッケージ識別子．ひな形は `HajiMen.HajimeIME`(発行元は .msi の Manufacturer `haji.men` に合わせた)．`KikuchiTomo.HajimeIME` でもよい．初回の PR のあとは変えにくい
3. Homebrew のタップと Scoop の bucket のリポジトリ名(下の案)
4. Windows の .msi への署名(`WINDOWS_CODE_SIGNING=certum`)を，winget に出す前に有効にするか
5. 更新を人が行うか，後でタップと bucket のリポジトリに自動の更新を入れるか(下の「更新の自動化」)

## 見込み

| 登録先 | 見込み | 理由 |
|---|---|---|
| Homebrew 自分のタップ | 出せる | 審査なし．公証済みの .pkg を使う |
| Homebrew 公式 | 今は難しい | 星の基準に足りない(4 に対して 75 以上)．増えてから |
| winget | 出せる可能性が高い．通るかは出してみないと分からない | 署名は必須でない．自動検査で署名のない 320 MB の .msi が検知されるかは未確認 |
| Scoop 自分の bucket | 出せるが，Windows で試す必要がある | 作りは .msi を `msiexec` に渡す．動作は未確認 |
| Scoop 公式 | 難しい | システムに入れる作りが前提と合わない可能性が高い．条件の文書は未確認 |
| AUR | Linux の配布物を載せた最初のリリースのあとに出せる | `PKGBUILD` は #619 で用意済み．提出の決まりの文書は未確認 |

## Homebrew(cask)

### 利用者が用意するもの

- GitHub のリポジトリ `KikuchiTomo/homebrew-tap`(名前の `homebrew-` の接頭辞が要る．これで利用者は `brew tap KikuchiTomo/tap` と短く書ける)．公開で作る
- Mac(`brew audit`・`brew style`・実際に入れる確認に使う)

### 最初の登録

1. `render.sh` で `out/homebrew/hajime-ime.rb` を作る
2. タップのリポジトリの `Casks/hajime-ime.rb` に置く
3. Mac で `brew audit --cask --online KikuchiTomo/tap/hajime-ime` と `brew style KikuchiTomo/tap/hajime-ime` を通す
4. Mac で `brew install --cask KikuchiTomo/tap/hajime-ime` を試す．ログアウトして入力ソースに「はじめ」が出ること，`brew uninstall --cask` で `/Library/Input Methods/Hajime.app` が消えることを確かめる
5. タップに push する

利用者の入れ方:

```sh
brew install --cask KikuchiTomo/tap/hajime-ime
```

ひな形の `auto_updates true` は，アプリの「更新を確認」(HajimeUpdater)が .pkg を入れるため．

### 版の更新

1. 新しいリリースを作る(`release.yml`)
2. `render.sh` を動かして `hajime-ime.rb` を作り，タップの `Casks/` に上書きして push する
3. `brew livecheck KikuchiTomo/tap/hajime-ime` で，新しい版を見つけられることも確かめる

## winget

### 利用者が用意するもの

- GitHub のアカウント．`microsoft/winget-pkgs` の fork(PR の元になる)
- `wingetcreate` を使うなら，GitHub の個人用アクセストークン(`public_repo`)
- Windows の環境(`winget validate`・Windows Sandbox での試験に使う)

### 最初の登録

1. `render.sh` で `out/winget/X.Y.Z/` の 4 ファイルを作る(`--product-code` と `--release-date` も付ける)
2. `winget validate --manifest out/winget/X.Y.Z` を通す
3. winget-pkgs を取得し，`Tools\SandboxTest.ps1` で Windows Sandbox に入れて試す．画面なしで入ること，再起動の案内，アンインストールを確かめる
4. fork の `manifests/h/HajiMen/HajimeIME/X.Y.Z/` に 4 ファイルを置き，`microsoft/winget-pkgs` に PR を出す．1 つの PR に 1 つの版だけ
5. 自動の検査(URL・ハッシュ・ウイルス対策ソフトでの走査・入れと消し)と，人の審査の結果を，PR のラベルで見る．`Needs-Author-Feedback` は 10 日で閉じられる

`wingetcreate new <.msi の URL>` で対話的に作る方法もある．その場合も，ひな形の `AppsAndFeaturesEntries` と日本語のロケールのファイルを足す．

### 版の更新

`wingetcreate update HajiMen.HajimeIME --version X.Y.Z --urls https://github.com/KikuchiTomo/Hajime/releases/download/vX.Y.Z/Hajime-IME-X.Y.Z.msi --submit`(トークンが要る)．ProductCode と SHA-256 は `wingetcreate` が .msi から読む．手でするなら，`render.sh` で作った 4 ファイルで同じ PR を出す．

## Scoop

### 利用者が用意するもの

- GitHub のリポジトリ(案: `KikuchiTomo/scoop-bucket`．公開で作り，Topic に `scoop-bucket` を付けると Scoop Directory に載る)
- Windows の環境で Scoop を入れたもの(確認に使う)

### 最初の登録

1. `render.sh` で `out/scoop/hajime-ime.json` を作る
2. bucket のリポジトリの `bucket/hajime-ime.json` に置く(Scoop の BucketTemplate を使うと CI と 4 時間ごとの更新の流れが付く)
3. Windows で `scoop bucket add hajime <bucket の URL>` と `scoop install hajime/hajime-ime` を試す．次を確かめる: .msi が展開されずに `msiexec` で入ること，UAC の昇格が通ること，`scoop uninstall` で消えること，入れたあとの再起動の案内
4. 動かなければ，`installer`・`uninstaller` の作りを直してから push する(このひな形は未確認)

利用者の入れ方:

```powershell
scoop bucket add hajime https://github.com/KikuchiTomo/scoop-bucket
scoop install hajime-ime
```

### 版の更新

マニフェストの `checkver`(GitHub のリリース)と `autoupdate`(`SHA256SUMS.txt` からハッシュ)で，bucket の側が自動で上げる．手でするなら `render.sh` で作り直して push する．

## AUR

### 利用者が用意するもの

- AUR のアカウント(`aur.archlinux.org`)
- 専用の SSH の鍵．公開鍵を AUR の「My Account」に登録する
- Arch Linux の環境(`makepkg`・`namcap` で確かめる．Docker の `archlinux` でもよい)．`makepkg` は root では動かない

提出の手順は Arch の Wiki で確かめられなかったので，初回の前に公式の文書(AUR submission guidelines)を読み直すこと．

### 最初の登録

1. Linux の配布物を載せた最初のリリースを作る
2. `render.sh` で `out/aur/PKGBUILD` を作る．Arch Linux で `.SRCINFO` も作る(`makepkg --printsrcinfo > .SRCINFO`)
3. Arch Linux で `makepkg -si` と `namcap PKGBUILD` を試す．`fcitx5` か `ibus` で入力できることを確かめる
4. `git clone ssh://aur@aur.archlinux.org/hajime-ime-bin.git`(空のリポジトリができる)に `PKGBUILD` と `.SRCINFO` を置き，commit して push する

### 版の更新

新しいリリースのあと，`render.sh` で `PKGBUILD`(`pkgver`・`sha256sums`)と `.SRCINFO` を作り直し，同じリポジトリに commit して push する．中身が変わらないときは `pkgrel` を上げる．

## 更新の自動化(任意．今は入れていない)

登録先ごとのリポジトリへの push や PR には，利用者が作るトークンか SSH の鍵が要る．これを `release.yml` に入れると，タグを付けただけで外へ送る流れになる．入れるなら，別の workflow に分け，environment の承認を付け，既定では動かない形にする．利用者の了解を得てから．

## 確かめたこと・確かめていないこと

- 確かめた: `render.sh` が v0.4.4 の `SHA256SUMS.txt` から Homebrew・Scoop・winget を作ること，Scoop のマニフェストが JSON として読めること，Linux の tar のハッシュがあるときに PKGBUILD を作ること，`render.sh` の構文
- 確かめていない: `brew audit`，`winget validate`，`scoop install`，`makepkg`，AUR への push，winget の検査．Linux のこの環境では動かせない
