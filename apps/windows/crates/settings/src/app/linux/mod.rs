#![forbid(unsafe_code)]

//! OS の呼び出し(Linux)．Windows の app/ffi と同じ名前のモジュールと関数を置き，設定の画面のほかのモジュールは
//! OS を意識せずに使う．GTK 3・cairo・pango の C の関数は linux-ui の crate が呼ぶので，ここには unsafe を書かない

/// 描く層．Windows の Direct2D のモジュール(ffi::d2d)と同じ名前で使えるようにする
pub mod draw;
pub use draw as d2d;
pub mod edit;
pub mod frame;
mod icons;
#[expect(dead_code, reason = "初期設定ウィザードにつなぐまで使わない")]
pub mod input_source;
pub mod net;
pub mod notify;
pub mod os;
mod state;
pub mod uia;
mod win32;

pub use state::*;
pub use win32::*;
