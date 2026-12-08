#![forbid(unsafe_code)]

//! OS に入っている書体の一覧(設定の画面の書体の一覧と，カスタムテーマの書体を引くのに使う)

use crate::fonts::InstalledFace;

pub fn installed() -> Vec<InstalledFace> {
    linux_ui::fontconfig::faces()
        .into_iter()
        // PostScript 名の無い書体(古い形式のビットマップの書体など)は，設定の値で指せないので出さない
        .filter(|face| !face.postscript.is_empty())
        .map(|face| InstalledFace {
            family: face.family,
            family_label: face.family_label,
            postscript: face.postscript,
            label: face.style,
            weight: face.weight,
            italic: face.italic,
            stretch: face.stretch,
        })
        .collect()
}
