//! Linux の候補ウィンドウと設定の画面が使う，GTK 3・cairo・pango を呼ぶラッパー(docs/dev/adr/0012-linux.md)．
//! Windows の Direct2D・DirectWrite・Win32 に当たる．依存する crate を増やさないよう，OS に入っている共有ライブラリの
//! C の関数を直接呼ぶ(sys)．ほかの crate には安全な型だけを見せる．Linux のほかでは中身の無い crate になる
#![cfg(target_os = "linux")]
#![deny(unsafe_code)]

pub mod cairo;
pub mod fontconfig;
pub mod pango;
mod sys;

// ウィンドウ・イベントループ・デスクトップの設定は GTK 3 を使う．機能 gtk(既定で有効)を外すと，画像を描く部分(cairo・pango・fontconfig)だけになる．
// ほかのプロセスの中で画像だけを描く Fcitx 5 のアドオンは，GTK を読み込まないよう外して使う
#[cfg(feature = "gtk")]
pub mod dialog;
#[cfg(feature = "gtk")]
pub mod gtk;
#[cfg(feature = "gtk")]
pub mod runtime;
#[cfg(feature = "gtk")]
pub mod session;
#[cfg(feature = "gtk")]
pub mod toplevel;
#[cfg(feature = "gtk")]
pub mod zinnia;
