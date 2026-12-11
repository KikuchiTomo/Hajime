#![deny(unsafe_code)]

pub mod announce;
pub mod fonts;
pub mod geometry;
pub mod handwriting;
pub mod icon;
pub mod keys;
pub mod motion;
pub mod palette;
pub mod scene;
pub mod strings;
pub mod theme;

#[cfg(all(any(windows, target_os = "linux"), feature = "window"))]
pub mod app;
// ウィンドウを持たない作り(機能 window を外したとき)は，描く層と，ウィンドウに依らない覚え書きだけを app の名前で読み込む
#[cfg(all(target_os = "linux", not(feature = "window")))]
#[path = "app/headless.rs"]
pub mod app;

#[cfg(target_os = "linux")]
pub mod popup;
