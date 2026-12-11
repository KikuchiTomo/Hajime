//! 手書きで文字を探すウィンドウ(R-14)．エンジンの showHandwriting で開き，選んだ文字をエンジンに送る．
//! 線と候補の状態(`ink`)，寸法(`layout`)，枠の色と部品の様子(`chrome`)は描画から分けて試す．ウィンドウ・描画・認識は `ffi` に置く

pub mod chrome;
pub mod ink;
pub mod layout;
pub mod strings;

#[cfg(all(any(windows, target_os = "linux"), feature = "window"))]
pub mod ffi;
