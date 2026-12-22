//! 初期設定で選ぶ「入力モードの切り替えキー」の選択肢．標準のキー設定は，日本語のキーボードにしか無いキー
//! (無変換・変換・半角/全角)だけで切り替えるので，それらの無いキーボードの人には，押せるキーの選択肢を出す

/// 使っているキーボードについて分かっていること
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Keyboard {
    /// 日本語のキーがある．調べられないときも，あるものとして扱う
    Japanese,
    /// 日本語のキーが無い．alt_gr は，右の Alt を文字の入力に使う配列か
    WithoutJapaneseKeys { alt_gr: bool },
    /// 日本語でない配列に設定されている．実物にキーがあるかは分からない
    OtherLayout { alt_gr: bool },
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SwitchKey {
    /// 無変換で英数，変換で日本語
    Separate,
    /// 半角/全角で切り替え
    Single,
    /// 左の Alt だけを押して英数，右の Alt だけを押して日本語
    Alt,
    /// Ctrl + Space で切り替え
    ControlSpace,
}

/// Alt の選択肢を推奨にするか．Windows の Chromium のアプリでは，Alt だけを押すとメニューに移るので，直るまで Ctrl + Space を推奨にする
const RECOMMENDS_ALT: bool = !cfg!(windows);

/// 並べる選択肢と，その中で推奨するもの．標準のキー設定のままでよければ None
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Choices {
    pub keys: Vec<SwitchKey>,
    pub recommended: Option<SwitchKey>,
}

pub fn choices(keyboard: Keyboard) -> Choices {
    choices_when(keyboard, RECOMMENDS_ALT)
}

fn choices_when(keyboard: Keyboard, recommends_alt: bool) -> Choices {
    let japanese = [SwitchKey::Separate, SwitchKey::Single];
    let (mut keys, alt_gr) = match keyboard {
        Keyboard::Japanese => {
            return Choices {
                keys: japanese.to_vec(),
                recommended: None,
            }
        }
        Keyboard::WithoutJapaneseKeys { alt_gr } => (Vec::new(), alt_gr),
        Keyboard::OtherLayout { alt_gr } => (japanese.to_vec(), alt_gr),
    };
    if !alt_gr {
        keys.push(SwitchKey::Alt);
    }
    keys.push(SwitchKey::ControlSpace);
    Choices {
        keys,
        recommended: Some(if recommends_alt && !alt_gr {
            SwitchKey::Alt
        } else {
            SwitchKey::ControlSpace
        }),
    }
}

/// XKB の配列の名前(「us」「us+dvorak」)から，キーボードについて分かること
pub fn xkb_keyboard(layout: &str) -> Keyboard {
    /// 右の Alt を文字の入力に使わないと確かめた配列(xkeyboard-config の symbols/us)．ほかの配列は使うものとして扱う
    const PLAIN: [&str; 2] = ["us", "us+dvorak"];
    let name = layout.split('+').next().unwrap_or_default();
    match name {
        "" | "jp" | "nec_vndr/jp" => Keyboard::Japanese,
        _ => Keyboard::OtherLayout {
            alt_gr: !PLAIN.contains(&layout),
        },
    }
}

/// OS のキーボードの設定のファイルから，XKB の配列の名前(「us+dvorak」の形)．複数の配列があれば初めのもの．
/// 「XKBLAYOUT="us"」の形(Debian 系)と，「Option "XkbLayout" "us"」の形(X.Org の設定)を読む
pub fn system_xkb_layout(text: &str) -> Option<String> {
    let value = |name: &str| {
        text.lines().find_map(|line| {
            let mut words = line
                .split(['"', '\'', '=', ' ', '\t'])
                .filter(|word| !word.is_empty())
                .skip_while(|word| word.eq_ignore_ascii_case("Option"));
            let found = words.next()?.eq_ignore_ascii_case(name);
            found.then(|| {
                let names = words.next().unwrap_or_default();
                names.split(',').next().unwrap_or_default().to_owned()
            })
        })
    };
    let layout = value("XkbLayout").filter(|layout| !layout.is_empty())?;
    Some(match value("XkbVariant") {
        Some(variant) if !variant.is_empty() => format!("{layout}+{variant}"),
        _ => layout,
    })
}

#[cfg(test)]
mod tests {
    use super::SwitchKey::*;
    use super::*;

    #[test]
    fn 日本語のキーがあれば_今の選択肢のまま() {
        let choices = choices(Keyboard::Japanese);
        assert_eq!(choices.keys, [Separate, Single]);
        assert_eq!(choices.recommended, None);
    }

    #[test]
    fn 日本語のキーが無ければ_押せるキーだけを出す() {
        let keyboard = Keyboard::WithoutJapaneseKeys { alt_gr: false };
        assert_eq!(choices(keyboard).keys, [Alt, ControlSpace]);
        assert_eq!(choices_when(keyboard, true).recommended, Some(Alt));
        assert_eq!(
            choices_when(keyboard, false).recommended,
            Some(ControlSpace)
        );
    }

    #[test]
    fn 分からなければ_今の選択肢も残す() {
        let choices = choices_when(xkb_keyboard("us"), true);
        assert_eq!(choices.keys, [Separate, Single, Alt, ControlSpace]);
        assert_eq!(choices.recommended, Some(Alt));
    }

    #[test]
    fn 右の_alt_で文字を打つ配列には_alt_を出さない() {
        for layout in ["de", "us+intl", "us+colemak"] {
            let choices = choices_when(xkb_keyboard(layout), true);
            assert_eq!(choices.keys, [Separate, Single, ControlSpace], "{layout}");
            assert_eq!(choices.recommended, Some(ControlSpace), "{layout}");
        }
        for layout in ["jp", "jp+kana", ""] {
            assert_eq!(xkb_keyboard(layout), Keyboard::Japanese, "{layout}");
        }
    }

    #[test]
    fn os_の設定のファイルから配列を読む() {
        let read = |text: &str| system_xkb_layout(text);
        let debian = "# 説明 XKBLAYOUT\nXKBMODEL=\"pc105\"\nXKBLAYOUT=\"us\"\nXKBVARIANT=\"\"\n";
        assert_eq!(read(debian).as_deref(), Some("us"));
        let several = "XKBLAYOUT=us,jp\nXKBVARIANT=dvorak,\n";
        assert_eq!(read(several).as_deref(), Some("us+dvorak"));
        let xorg = "Section \"InputClass\"\n    Option \"XkbLayout\" \"jp\"\nEndSection\n";
        assert_eq!(read(xorg).as_deref(), Some("jp"));
        assert_eq!(read("XKBLAYOUT=\"\"\n"), None);
        assert_eq!(read(""), None);
    }
}
