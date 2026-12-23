# tools

| スクリプト | 役割 |
|---|---|
| `check/check_skills.py` | `.claude/skills/` のスキルの frontmatter と長さを確かめる |
| `check/check_settings_fields.py` | 設定のすべての項目が，macOS と Windows の設定画面に部品があり，core のテストで値を変えて確かめているかを調べる(`make check`) |
| `macos/check_settings_ui.py` | Debug でビルドした Hajime Debug の設定画面を System Events で操作し，すべての項目が使えるかを表にする(手で動かす) |
| `tokens/check_contrast.py` | デザイントークンの色の組み合わせのコントラスト比を確かめる |
| `tokens/generate_swift.py` | デザイントークンから macOS 用の Swift のコードを作る |
| `onboarding/generate.py` | 初期設定ウィザードの文と場面(`design/onboarding/pages.json`)を検査し，Swift のソースに入れる(`make onboarding`) |
| `onboarding/scenes.py` | 見本の場面を本物のエンジンで動かした結果と比べる(`make check-onboarding-scenes`)か，候補の中身を書き込む(`make onboarding-scenes`)．AI のモデルと同梱の辞書が要る |
| `github/apply_repository_settings.sh` | GitHub のマージの方式・ルールセット・セキュリティ機能・ラベルを設定する |
| `macos/install.sh` | macOS の入力メソッドをビルドして入れる |
| `evaluation/fetch_ajimee.sh` | かな漢字変換の評価に使う AJIMEE-Bench を取得し，`evaluation/ajimee.py` で評価用の TSV にする(`make fetch-evaluation`) |
| `evaluation/complementarity.py` | 変換エンジンどうしの相補性(単独の正解率・どれかが正解した割合・食い違う割合と，差の信頼区間)を測る(`make evaluate-engines`) |
| `evaluation/reranking.py` | 検証木の点数で候補を並べ替えたときの効果(Acc@3・MRR)を，書き出した候補と点数から見積もる(`make evaluate-engines`) |
| `evaluation/wikidata_vocabulary.py` | Wikidata の仮名表記から，人名・地名・その他の語彙の変換を評価する `core/Evaluation/vocabulary-*.tsv` を作る |
| `site/make_site_images.py` | Debug の Hajime Debug が書き出した画面(`--render-snapshots`)を色の面に置き，ラベルと引き出し線を添えて，公式サイトのトップページの説明用の画像を作る |
| `site/render_html.swift` | HTML を WKWebView で描いて PNG に書き出す(`make_site_images.py` が使う) |
| `thesaurus/wordnet.py` | 日本語 WordNet(利用者が取得した XML)から，連想の辞書に取り込むファイルを作る |

Python のスクリプトは標準ライブラリだけで動く．
