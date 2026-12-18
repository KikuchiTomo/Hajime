#![forbid(unsafe_code)]

//! ウィンドウを持たない作り(機能 window を外したとき)の app．場面を cairo と pango で描く層(render)と，
//! ウィンドウに依らない覚え書き(steady)だけを読み込む．候補ウィンドウのプロセスのウィンドウ・時計・エンジンとの接続は入れない．
//! Fcitx 5 のアドオンが popup から使う

#[path = "linux/fonts.rs"]
pub mod fonts;
#[path = "linux/render.rs"]
pub(crate) mod render;
// ウィンドウの位置の覚え書き(anchor)は使わない
#[allow(dead_code)]
#[path = "steady.rs"]
pub(crate) mod steady;
// 小さくなった枝を遅れて縮める覚え書き(R-17)．候補ウィンドウと同じ判定を使う
#[path = "shrink.rs"]
pub(crate) mod shrink;
