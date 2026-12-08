#![forbid(unsafe_code)]

//! 窓を持たない作り(機能 window を外したとき)の app．場面を cairo と pango で描く層(render)と，
//! 窓に依らない覚え書き(steady)だけを読み込む．候補ウィンドウのプロセスの窓・時計・エンジンとの接続は入れない．
//! Fcitx 5 のアドオンが popup から使う

#[path = "linux/fonts.rs"]
pub mod fonts;
#[path = "linux/render.rs"]
pub(crate) mod render;
// 窓の位置の覚え書き(anchor)は使わない
#[allow(dead_code)]
#[path = "steady.rs"]
pub(crate) mod steady;
