#![forbid(unsafe_code)]

//! 手書きの窓(Linux)．まだ窓を作っていないので，開く指示を受けても何も出さない

use crate::theme::ResolvedTheme;
use ipc::Rect;

pub fn show(
    _anchor: Option<Rect>,
    _recognition_delay_milliseconds: u32,
    _recognition_timeout_milliseconds: u32,
    _theme: ResolvedTheme,
    _dark: bool,
) {
}

pub fn hide() {}
