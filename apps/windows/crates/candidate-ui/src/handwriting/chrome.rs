#![forbid(unsafe_code)]

//! 手書きのウィンドウの枠の色と，描くときの部品の様子．描く層(Windows は Direct2D，Linux は cairo)が同じものを使う

use super::layout::Control;
use crate::theme::{Color, ResolvedTheme};
use tokens::{handwriting_windows, settings_windows, SettingsPalette};

/// 書く欄の背景がこれより透けていれば，欄の背景を入力欄の色にする(macOS の textBackgroundColor と同じ扱い)
const OPAQUE_ENOUGH: f32 = 0.5;

/// ウィンドウの枠の色．Windows 11 の色(ライトかダーク)と，閉じるボタンの赤
#[derive(Debug, Clone, Copy)]
pub struct Chrome {
    pub palette: SettingsPalette,
    pub close_hover: Color,
    pub close_pressed: Color,
    pub close_text: Color,
}

impl Chrome {
    pub fn new(dark: bool) -> Self {
        if dark {
            Self {
                palette: settings_windows::DARK,
                close_hover: Color::rgb(handwriting_windows::dark::CLOSE_HOVER),
                close_pressed: Color::rgb(handwriting_windows::dark::CLOSE_PRESSED),
                close_text: Color::rgb(handwriting_windows::dark::CLOSE_TEXT),
            }
        } else {
            Self {
                palette: settings_windows::LIGHT,
                close_hover: Color::rgb(handwriting_windows::light::CLOSE_HOVER),
                close_pressed: Color::rgb(handwriting_windows::light::CLOSE_PRESSED),
                close_text: Color::rgb(handwriting_windows::light::CLOSE_TEXT),
            }
        }
    }

    pub fn color(rgb: tokens::Rgb) -> Color {
        Color::rgb(rgb)
    }

    /// 書く欄の背景．macOS と同じくテーマの背景を使い，透ける背景(すりガラス)なら入力欄の色にする
    pub fn canvas_ground(&self, theme: &ResolvedTheme) -> Color {
        if theme.surface.alpha < OPAQUE_ENOUGH {
            Self::color(self.palette.control)
        } else {
            theme.surface.with_alpha(1.0)
        }
    }
}

/// 描くときの部品の様子(ポインタを置いた・押している部品，書く欄の案内)
#[derive(Debug, Clone, Copy, Default)]
pub struct State<'a> {
    pub hovered: Option<Control>,
    pub pressed: Option<Control>,
    /// 候補の行に出す案内(認識できないとき)
    pub note: Option<&'a str>,
}

/// ボタンの様子
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Look {
    Rest,
    Hover,
    Pressed,
    Disabled,
}

impl State<'_> {
    /// control の様子．enabled でなければ押せない見た目にする
    pub fn look(&self, control: Control, enabled: bool) -> Look {
        if !enabled {
            Look::Disabled
        } else if self.pressed == Some(control) && self.hovered == Some(control) {
            Look::Pressed
        } else if self.hovered == Some(control) && self.pressed.is_none() {
            Look::Hover
        } else {
            Look::Rest
        }
    }
}
