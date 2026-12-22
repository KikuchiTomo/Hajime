# design

- `tokens/tokens.json`: 色・寸法・動きの値の唯一の置き場所(Design Tokens Community Group の形式)
- `onboarding/pages.json`: 初期設定ウィザードの章・ページ・場面・文(3 つの OS で共通)．`frames.json` と `lines.json` は，テストが書き出すコマと折り返しの正解
- `mockups/`: 候補ウィンドウなどのモックアップ

候補の横に添える説明(絵文字の名前)は，テーマの `text-detail` で描く．候補の文字よりはっきり薄く，背景との比を 4.5:1 以上にする．
選んでいる行の説明は色を持たず，`selection-text` を `opacity.candidate.selected-detail` の濃さで `selection` に重ねて決める(4.5:1 に届かなければ，届くところまで濃くする)．

決まりは [docs/dev/DESIGN-SYSTEM.md](../docs/dev/DESIGN-SYSTEM.md)．値を変えたら `make tokens` でコントラストを確かめる．
