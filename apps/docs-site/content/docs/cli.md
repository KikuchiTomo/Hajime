---
title: コマンド
description: コマンド hajime-ime で，エディタやスクリプトから Hajime IME を操作する方法
---

`hajime-ime` は，ほかのプログラムから Hajime IME を操作するコマンドです．エディタ・ターミナル・自動化ツールから，入力モードの切り替え，設定の変更，ユーザー辞書の編集ができます．

macOS・Windows・Linux で使用できます．Hajime IME と一緒にインストールされ，PATH の設定は要りません．Windows では，インストール後に開いたターミナルから使用してください．

```sh
hajime-ime mode direct     # 英数に切り替え
hajime-ime mode            # 今の入力モードを表示
hajime-ime help            # 使い方を表示
```

操作できるのは，ログイン中のユーザー自身の Hajime IME だけです．ネットワークからは操作できず，コマンドも通信しません．

## 入力モード

| コマンド | 動作 |
|---|---|
| `hajime-ime mode` | 今の入力モードを `japanese` か `direct` で表示 |
| `hajime-ime mode japanese` | 日本語に切り替え(`kana` も同じ) |
| `hajime-ime mode direct` | 英数に切り替え(`eisu` も同じ) |
| `hajime-ime mode toggle` | 日本語と英数を切り替え |

対象は，今フォーカスのある入力欄です．Hajime IME を使用している入力欄が無いときは，終了コード 4 で終わります．
入力中の文字があるときにモードを変えると，キーで切り替えたときと同じく確定します．

Vim でノーマルモードに戻ったときに英数へ切り替えるには，`.vimrc` に次の行を追加します．

```vim
autocmd InsertLeave * silent! call system('hajime-ime mode direct')
```

AutoHotkey から切り替えるには，次のように書きます．

```autohotkey
RunWait "hajime-ime mode toggle",, "Hide"
```

macOS の Hammerspoon では，コマンドの場所を指定します．

```lua
hs.execute("/usr/local/bin/hajime-ime mode direct")
```

## 動作の確認

| コマンド | 動作 |
|---|---|
| `hajime-ime status` | 動作しているか，動作中のバージョン，入力モードを表示 |
| `hajime-ime status --json` | 同じ内容を JSON で表示 |
| `hajime-ime version` | コマンドのバージョンを表示 |

```json
{"mode":"japanese","running":true,"version":"1.2.3"}
```

動作していないときは `running` が `false` になり，終了コード 3 で終わります．分からない値と，Hajime IME を使用している入力欄が無いときの `mode` は `null` です．

## 設定

| コマンド | 動作 |
|---|---|
| `hajime-ime settings list` | 設定の名前と値を一覧表示 |
| `hajime-ime settings get <名前>` | 設定の値を表示 |
| `hajime-ime settings set <名前> <値>` | 設定を変更 |

`list` と `get` に `--json` を付けると，JSON で表示します．

```sh
hajime-ime settings set liveConversion false
```

変更できるのは，オンとオフ(`true`・`false`)，数，選択肢の設定です．範囲の外の数は範囲内に収め，収めた値を表示して終了コード 1 で終わります．選択肢に無い値は，変更せずに終了コード 2 で終わります．
次の設定は，値の表示だけができます．変更には設定画面を使用してください．

- キーの割り当てやローマ字テーブルなど，一覧の形の設定
- 更新の自動確認(`checksForUpdates`)
- AI の設定(`zenzaiModel`・`jinenModel`・`aiUsage`)

## ユーザー辞書

| コマンド | 動作 |
|---|---|
| `hajime-ime dictionary list` | 登録した語を「読み・語・品詞・コメント」のタブ区切りで表示．`--json` も使用可能 |
| `hajime-ime dictionary add <読み> <語>` | 語を追加．登録済みの語はそのまま |
| `hajime-ime dictionary remove <読み> <語>` | 語を削除 |
| `hajime-ime dictionary add -` | 標準入力から，1 行に 1 語ずつ追加 |
| `hajime-ime dictionary remove -` | 標準入力にある語を削除 |

標準入力の行は「読み」「語」をタブで区切ります．`list` の出力や，設定画面で書き出したファイルもそのまま渡せます．

```sh
hajime-ime dictionary list > words.tsv
hajime-ime dictionary add - < words.tsv
```

> [!NOTE]
> `add` と `remove` に直接書いた語は，シェルの履歴に残ります．残したくない語は標準入力から渡してください．

## 画面を開く

| コマンド | 動作 |
|---|---|
| `hajime-ime open settings` | 設定画面を開く |
| `hajime-ime open setup` | 初期設定を開く |

## 終了コード

結果は標準出力に，エラーは標準エラーに出力します．

| コード | 意味 |
|---|---|
| 0 | 成功 |
| 1 | 失敗．応答が無い，保存できない，登録されていない語を削除しようとしたなど |
| 2 | 使い方の誤り．無いコマンドや設定の名前，使えない値など |
| 3 | Hajime IME が動作していない |
| 4 | フォーカスのある入力欄で Hajime IME を使用していない |
