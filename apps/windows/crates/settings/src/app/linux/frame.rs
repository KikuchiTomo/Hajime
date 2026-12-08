#![forbid(unsafe_code)]

//! 窓の枠(Windows は ffi/frame.rs．タイトルバーを窓の中に入れて Mica の背景に描く)．
//! Linux ではタイトルバーをデスクトップ(ウィンドウマネージャー)が描くので，窓の中には入れない．高さはいつも 0 を答える

use super::os::{HWND, LPARAM, LRESULT, WPARAM};

/// 窓の中に入れたタイトルバーの高さ(ピクセル)．入れないので 0
pub fn title_bar(_window: HWND) -> i32 {
    0
}

pub fn set_title_bar(_window: HWND, _height: i32) {}

pub fn remove_title_bar(_window: HWND) {}

/// 枠のメッセージ(閉じるボタン・動かす・大きさを変える)は来ない
pub fn message(_window: HWND, _message: u32, _wparam: WPARAM, _lparam: LPARAM) -> Option<LRESULT> {
    None
}
