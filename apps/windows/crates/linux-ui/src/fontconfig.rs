//! fontconfig から，OS に入っている書体の一覧を読む(Windows の DirectWrite の書体の集まりに当たる)
#![allow(unsafe_code)]

use crate::sys;
use std::ffi::{c_char, CStr, CString};
use std::os::unix::ffi::OsStrExt;
use std::path::Path;

/// OS に入っている書体の 1 つ
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Face {
    /// 書体を作るときに渡すファミリーの名前(英語の名前)
    pub family: String,
    /// 日本語のファミリーの名前(無ければ family と同じ)
    pub family_label: String,
    /// PostScript 名(無ければ空)
    pub postscript: String,
    /// スタイルの名前(Regular・Bold など)
    pub style: String,
    /// 太さ(100〜1000．400 が標準)
    pub weight: u32,
    pub italic: bool,
    /// 幅(1〜9．5 が標準)
    pub stretch: u32,
}

/// 配布物に入れた書体のファイルを，OS に入れずにこのプロセスだけで使えるようにする．書体を初めて使う前に呼ぶ
pub fn add_application_font(path: &Path) -> bool {
    let Ok(path) = CString::new(path.as_os_str().as_bytes()) else {
        return false;
    };
    // SAFETY: path は NUL で終わる．fontconfig はファイルの名前を自分で写して持つ
    unsafe { sys::FcConfigAppFontAddFile(sys::FcConfigGetCurrent(), path.as_ptr().cast()) != 0 }
}

/// fontconfig の幅(50〜200．100 が標準)を 1〜9 にする
fn stretch(width: i32) -> u32 {
    match width {
        ..=56 => 1,
        57..=68 => 2,
        69..=81 => 3,
        82..=93 => 4,
        94..=106 => 5,
        107..=118 => 6,
        119..=137 => 7,
        138..=175 => 8,
        _ => 9,
    }
}

/// OS に入っている書体(add_application_font で足した書体も含む)
pub fn faces() -> Vec<Face> {
    const FAMILY: &CStr = c"family";
    const FAMILY_LANGUAGE: &CStr = c"familylang";
    const STYLE: &CStr = c"style";
    const POSTSCRIPT: &CStr = c"postscriptname";
    const WEIGHT: &CStr = c"weight";
    const SLANT: &CStr = c"slant";
    const WIDTH: &CStr = c"width";
    let mut result = Vec::new();
    // SAFETY: 作った条件・項目の組・結果は，この関数の終わりで destroy する．結果の中の文字列は結果が持ち，destroy の前に写す
    unsafe {
        let pattern = sys::FcPatternCreate();
        let objects = sys::FcObjectSetCreate();
        if pattern.is_null() || objects.is_null() {
            return result;
        }
        for object in [
            FAMILY,
            FAMILY_LANGUAGE,
            STYLE,
            POSTSCRIPT,
            WEIGHT,
            SLANT,
            WIDTH,
        ] {
            sys::FcObjectSetAdd(objects, object.as_ptr());
        }
        let set = sys::FcFontList(sys::FcConfigGetCurrent(), pattern, objects);
        if !set.is_null() {
            for index in 0..(*set).nfont.max(0) as usize {
                let font = *(*set).fonts.add(index);
                let text = |object: &CStr, position: i32| -> Option<String> {
                    let mut value = std::ptr::null_mut();
                    (sys::FcPatternGetString(font, object.as_ptr(), position, &mut value)
                        == sys::FC_RESULT_MATCH
                        && !value.is_null())
                    .then(|| {
                        CStr::from_ptr(value as *const c_char)
                            .to_string_lossy()
                            .into_owned()
                    })
                };
                let number = |object: &CStr| -> Option<i32> {
                    let mut value = 0;
                    (sys::FcPatternGetInteger(font, object.as_ptr(), 0, &mut value)
                        == sys::FC_RESULT_MATCH)
                        .then_some(value)
                };
                // ファミリーの名前は言語ごとに並ぶ．英語の名前で書体を作り，日本語の名前を画面に出す
                let mut names = Vec::new();
                let mut position = 0;
                while let Some(name) = text(FAMILY, position) {
                    names.push((name, text(FAMILY_LANGUAGE, position).unwrap_or_default()));
                    position += 1;
                }
                let named = |language: &str| {
                    names
                        .iter()
                        .find(|(_, tag)| tag == language)
                        .map(|(name, _)| name.clone())
                };
                let Some(family) =
                    named("en").or_else(|| names.first().map(|(name, _)| name.clone()))
                else {
                    continue;
                };
                result.push(Face {
                    family_label: named("ja").unwrap_or_else(|| family.clone()),
                    family,
                    postscript: text(POSTSCRIPT, 0).unwrap_or_default(),
                    style: text(STYLE, 0).unwrap_or_default(),
                    weight: number(WEIGHT)
                        .map_or(400, |weight| sys::FcWeightToOpenType(weight).max(1) as u32),
                    italic: number(SLANT).is_some_and(|slant| slant != sys::FC_SLANT_ROMAN),
                    stretch: stretch(number(WIDTH).unwrap_or(100)),
                });
            }
            sys::FcFontSetDestroy(set);
        }
        sys::FcObjectSetDestroy(objects);
        sys::FcPatternDestroy(pattern);
    }
    result
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn 幅は標準を_5_にした_1_から_9() {
        assert_eq!(stretch(100), 5);
        assert_eq!(stretch(50), 1);
        assert_eq!(stretch(75), 3);
        assert_eq!(stretch(200), 9);
    }
}
