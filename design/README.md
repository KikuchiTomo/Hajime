# design

- `tokens/tokens.json`: 色・寸法・動きの値の唯一の置き場所(Design Tokens Community Group の形式)
- `onboarding/pages.json`: 初期設定ウィザードの章・ページ・場面・文(3 つの OS で共通)．`frames.json` と `lines.json` は，テストが書き出すコマと折り返しの正解
- `mockups/`: 候補ウィンドウなどのモックアップ

決まりは [docs/dev/DESIGN-SYSTEM.md](../docs/dev/DESIGN-SYSTEM.md)．値を変えたら `make tokens` でコントラストを確かめる．
