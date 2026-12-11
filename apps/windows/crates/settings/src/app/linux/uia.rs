#![forbid(unsafe_code)]

//! 読み上げ(スクリーンリーダー)への橋渡し(Windows は ffi/uia.rs の UI Automation)．
//! Linux では，要素の木を読み上げ(AT-SPI)に渡す代わりに，フォーカスのある部品の名前・種類・状態を「知らせ」として読み上げてもらう
//! (フォーカスが動いたときと，その部品の状態が変わったとき)．スクリーンリーダーの側から部品をたどる・操作することはできない．
//! 打つ欄は GTK の欄なので，欄の中身は GTK が読み上げに渡す

use super::os::{HWND, LPARAM, LRESULT, WPARAM};
use crate::strings::linux::spoken;
use std::cell::{Cell, RefCell};

pub use crate::app::accessibility::{Act, Hooks, Node, Role};

thread_local! {
    /// ウィンドウが入れた，要素を聞く・操作を頼む関数
    static HOOKS: Cell<Option<Hooks>> = const { Cell::new(None) };
    /// 最後に読み上げてもらった文(同じ文を続けて読ませない)
    static SPOKEN: RefCell<Option<String>> = const { RefCell::new(None) };
}

pub fn install(hooks: Hooks) {
    HOOKS.with(|cell| cell.set(Some(hooks)));
}

/// 部品を読み上げる文．名前，種類，状態の順に並べる
fn describe(node: &Node) -> String {
    let role = match node.role {
        Role::Button => spoken::BUTTON,
        Role::CheckBox => spoken::CHECK_BOX,
        Role::ComboBox => spoken::COMBO_BOX,
        Role::ListItem => spoken::LIST_ITEM,
        Role::List => spoken::LIST,
        Role::Document => spoken::DOCUMENT,
        Role::Edit => spoken::EDIT,
        Role::Slider => spoken::SLIDER,
        Role::RadioButton => spoken::RADIO_BUTTON,
    };
    let mut parts = vec![node.name.as_str(), role];
    if let Some(value) = node.value.as_deref().filter(|value| !value.is_empty()) {
        parts.push(value);
    }
    if let Some(on) = node.toggled {
        parts.push(if on { spoken::ON } else { spoken::OFF });
    }
    if let Some(selected) = node.selected {
        parts.push(if selected {
            spoken::SELECTED
        } else {
            spoken::NOT_SELECTED
        });
    }
    if let Some(expanded) = node.expanded {
        parts.push(if expanded {
            spoken::EXPANDED
        } else {
            spoken::COLLAPSED
        });
    }
    if !node.enabled {
        parts.push(spoken::DISABLED);
    }
    parts.retain(|part| !part.is_empty());
    parts.join(spoken::SEPARATOR)
}

/// ウィンドウを描き終えた知らせ(win32::invalidate)．スクリーンリーダーを使う設定のとき，フォーカスのある部品を読み上げてもらう．
/// 前に読ませた文と同じなら何もしない(フォーカスも状態も変わっていない)
pub fn painted(window: HWND) {
    if !super::win32::screen_reader() {
        return;
    }
    let Some(hooks) = HOOKS.with(Cell::get) else {
        return;
    };
    let text = (hooks.nodes)()
        .iter()
        .find(|node| node.focused)
        .map(describe);
    let changed = SPOKEN.with(|spoken| {
        let mut spoken = spoken.borrow_mut();
        if *spoken == text {
            return false;
        }
        spoken.clone_from(&text);
        true
    });
    if let (true, Some(text)) = (changed, text) {
        super::win32::announce(window, &text);
    }
}

/// WM_GETOBJECT(UI Automation の求め)は Linux では届かない
pub fn get_object(_window: HWND, _wparam: WPARAM, _lparam: LPARAM) -> Option<LRESULT> {
    None
}

/// ウィンドウを消すときに，関数を外す
pub fn disconnect(_window: HWND) {
    HOOKS.with(|cell| cell.set(None));
    SPOKEN.with(|spoken| spoken.borrow_mut().take());
}

/// フォーカスが動いた知らせ．読み上げは，ウィンドウを描き終えたとき(painted)に今の状態から作る(ここではウィンドウの状態を借りている途中なので聞けない)
pub fn focus_changed(_window: HWND, _id: i32) {}
