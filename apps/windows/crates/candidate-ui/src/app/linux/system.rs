#![forbid(unsafe_code)]

//! Linux のデスクトップの外観を GTK の設定と GSettings から読む

use crate::theme::SystemLook;
use tokens::Rgb;

/// GNOME のアクセントカラーの名前(org.gnome.desktop.interface の accent-color)と，その色(libadwaita が決めている値)．
/// デスクトップが決めた色をそのまま使うので，デザイントークンには置かない
const ACCENTS: &[(&str, u32)] = &[
    ("blue", 0x3584E4),
    ("teal", 0x2190A4),
    ("green", 0x3A944A),
    ("yellow", 0xC88800),
    ("orange", 0xED5B00),
    ("red", 0xE62D42),
    ("pink", 0xD56199),
    ("purple", 0x9141AC),
    ("slate", 0x6F8396),
];

fn accent(name: &str) -> Option<Rgb> {
    ACCENTS
        .iter()
        .find(|(known, _)| *known == name)
        .map(|(_, color)| Rgb {
            red: (color >> 16) as u8,
            green: (color >> 8) as u8,
            blue: *color as u8,
        })
}

/// 今のデスクトップの外観．backdrop は，すりガラスの背景を使えるかをウィンドウで確かめた結果
pub fn look(backdrop: bool) -> SystemLook {
    let appearance = linux_ui::gtk::appearance();
    SystemLook {
        dark: appearance.dark,
        accent: appearance.accent.as_deref().and_then(accent),
        increase_contrast: appearance.high_contrast,
        backdrop,
    }
}

/// アニメーションを止める設定なら true(macOS の「視差効果を減らす」に当たる)
pub fn reduce_motion() -> bool {
    !linux_ui::gtk::appearance().animations
}

/// スクリーンリーダー(Orca など)が動いているか
pub fn screen_reader() -> bool {
    linux_ui::gtk::appearance().screen_reader
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn アクセントカラーは名前から色にし_知らない名前は使わない() {
        assert_eq!(
            accent("blue"),
            Some(Rgb {
                red: 0x35,
                green: 0x84,
                blue: 0xE4
            })
        );
        assert_eq!(accent("mauve"), None);
    }
}
