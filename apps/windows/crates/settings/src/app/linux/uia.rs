#![forbid(unsafe_code)]

//! 読み上げ(スクリーンリーダー)の口(Windows は ffi/uia.rs の UI Automation)．
//! Linux の読み上げ(AT-SPI)にはまだ要素を渡していない．窓の手続きが同じ呼び方のままで済むよう，同じ名前の何もしない関数を置く．
//! 打つ欄は GTK の欄なので，欄の中身は GTK が読み上げに渡す

use super::os::{HWND, LPARAM, LRESULT, WPARAM};
use std::cell::Cell;

pub use crate::app::accessibility::{Act, Hooks, Node, Role};

thread_local! {
    /// 窓が入れた，要素を聞く・操作を頼む口．AT-SPI に要素を渡すようにしたら，ここから引く
    static HOOKS: Cell<Option<Hooks>> = const { Cell::new(None) };
}

pub fn install(hooks: Hooks) {
    HOOKS.with(|cell| cell.set(Some(hooks)));
}

/// WM_GETOBJECT(UI Automation の求め)は Linux では届かない
pub fn get_object(_window: HWND, _wparam: WPARAM, _lparam: LPARAM) -> Option<LRESULT> {
    None
}

/// 窓を消すときに，口を外す
pub fn disconnect(_window: HWND) {
    HOOKS.with(|cell| cell.set(None));
}

/// フォーカスが動いた知らせ．渡す先が無いので何もしない
pub fn focus_changed(_window: HWND, _id: i32) {}
