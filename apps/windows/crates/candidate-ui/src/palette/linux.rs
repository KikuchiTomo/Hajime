#![forbid(unsafe_code)]

//! パレットの窓(Linux)．まだ窓を作っていないので，開く指示を受けても何も出さない．
//! エンジンは Linux ではパレットを開かない(hajime-engine-host の composition root)

use crate::theme::ResolvedTheme;
use ipc::{PalettePanel, Rect};

pub fn show(_panel: PalettePanel, _anchor: Option<Rect>, _theme: ResolvedTheme, _gap: i32) {}

pub fn hide() {}
