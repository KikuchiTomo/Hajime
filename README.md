<p align="center">
  <a href="https://haji.men"><img src="docs/assets/hajime-logo.png" alt="Hajime IME" width="560"></a>
</p>

[![Website](https://img.shields.io/badge/%E5%85%AC%E5%BC%8F%E3%82%B5%E3%82%A4%E3%83%88-haji.men-f2240f.svg)](https://haji.men)
[![Release](https://img.shields.io/github/v/release/KikuchiTomo/Hajime?filter=v*&sort=semver&label=release)](https://github.com/KikuchiTomo/Hajime/releases/latest)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![Platform](https://img.shields.io/badge/platform-macOS%2014%2B%20%7C%20Windows%2010%2B%20%7C%20Linux-lightgrey.svg)
[![Engine](https://img.shields.io/badge/engine-azooKey%20%2B%20Zenzai-6b4fbb.svg)](https://github.com/azooKey/AzooKeyKanaKanjiConverter)

macOS・Windows・Linux 向けの日本語入力システムです．

## 機能

- ライブ変換
- 変換候補のツリー表示
- 文節の調整・分割・入力し直し
- AI による打ち間違いの自動補正・もしかして予測変換
- 英単語のつづりの自動補正
- 英字入力
- 日本語の表現の連想変換
- 計算・郵便番号・日付と時刻・記号の変換
- ら抜き言葉・二重敬語などの指摘
- 手書き入力
- 辞書の取り込み
- キー操作とテーマのカスタマイズ
- アプリごとの入力設定
- 設定の同期とバックアップ

## インストール

| OS | 対応バージョン | ダウンロード |
|---|---|---|
| macOS | macOS 14 以降 | [最新のリリース](https://github.com/KikuchiTomo/Hajime/releases/latest) |
| Windows | Windows 10 22H2 以降(64 ビット) | [最新のリリース](https://github.com/KikuchiTomo/Hajime/releases/latest) |
| Linux | Ubuntu 22.04 以降，Debian 12 以降，Fedora，Arch Linux(x86_64．Fcitx 5 か IBus) | [最新のリリース](https://github.com/KikuchiTomo/Hajime/releases/latest) |

インストールしたあとは，PC の再起動をおすすめします．

## コード署名ポリシー

macOS 版は Apple の Developer ID の証明書で署名し，公証を受けています．Windows 版は現在未署名で，Certum の証明書で署名する予定です．詳細は [Code signing policy](https://haji.men/code-signing-policy/) をご覧ください．

## ライセンス

MIT License です([LICENSE](LICENSE))．

使っているオープンソースソフトウェアの著作権表示は，[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) にあります．

探索のデータと並べ直しの重みは CC BY-SA 4.0 で，日本語版 Wikipedia(CC BY-SA 4.0)，zenz-v2.5-dataset の Web の文(ODC-BY 1.0 と Common Crawl の利用条件)，Tatoeba(CC BY 2.0 FR)の文から作りました．元のデータの表示は THIRD_PARTY_NOTICES.md にあります．

脆弱性の報告は [SECURITY.md](SECURITY.md) をご覧ください．

English: [README.en.md](README.en.md)
