#![forbid(unsafe_code)]

//! 「更新を確認」(R-19)の流れ(Windows は app/update.rs．配布物を取り，確かめて，インストーラーを起動する)．
//! Linux 版は distro のパッケージ(.deb・.rpm)で配布し，入れ替えはパッケージの道具が行う(ADR 0012)．
//! アプリの中では配布物を取らず，通信もしない．利用者に尋ねて，最新のリリースのページをブラウザで開くだけにする

use super::ffi::os::WM_APP;
use super::ffi::{self, Window};
use super::window::{with_app, App};
use crate::strings::{linux, update as text};

/// 尋ねるウィンドウを，ウィンドウの手続きを返してから出すための知らせ
pub(super) const WM_UPDATE: u32 = WM_APP + 25;

#[derive(Default)]
pub struct Updater {
    /// 尋ねるウィンドウを出している(続けて押しても，ウィンドウを重ねない)
    asking: bool,
}

impl Updater {
    /// バージョンの行に出す今の状態．確かめている途中の表示は無いので，いつもバージョンを出す
    pub fn status(&self) -> Option<String> {
        None
    }
}

/// 「更新を確認」を押した．尋ねるウィンドウは状態を借りずに出すので，知らせを置いて手続きを返す
pub(super) fn start_check(app: &mut App) {
    if std::mem::replace(&mut app.update.asking, true) {
        return;
    }
    ffi::post(app.window, WM_UPDATE, 0, 0);
}

/// WM_UPDATE を受けた．リリースのページを開くかを尋ねる
pub(super) fn receive(window: Window) {
    let url = with_app(|app| app.catalog.latest_release_url.clone());
    let question = linux::update_by_package(env!("CARGO_PKG_VERSION"));
    let open = ffi::ask(window, text::TITLE, &question);
    with_app(|app| app.update.asking = false);
    if let (true, Some(url)) = (open, url) {
        ffi::open_url(&url);
    }
}
