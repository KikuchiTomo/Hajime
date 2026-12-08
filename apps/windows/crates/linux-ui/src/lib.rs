//! Linux の候補ウィンドウと設定の画面が使う，GTK 3・cairo・pango を呼ぶ口(docs/dev/adr/0012-linux.md)．
//! Windows の Direct2D・DirectWrite・Win32 に当たる．依存する crate を増やさないよう，OS に入っている共有ライブラリの
//! C の関数を直接呼ぶ(sys)．ほかの crate には安全な型だけを見せる．Linux のほかでは中身の無い crate になる
#![cfg(target_os = "linux")]
#![deny(unsafe_code)]

pub mod cairo;
pub mod dialog;
pub mod fontconfig;
pub mod gtk;
pub mod pango;
pub mod runtime;
mod sys;
pub mod toplevel;
pub mod zinnia;
