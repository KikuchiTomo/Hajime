#![forbid(unsafe_code)]

//! 設定の「キー配列」(ABC・US・Dvorak・Colemak・大西配列・Colemak-DH・Workman・Tomisuke 配列)で英字を打つための表．
//! macOS は OS の配列を入力先に対して切り替える(overrideKeyboard)が，Windows で配列を読み込むと利用者の配列の一覧が変わるので，
//! キーの位置(スキャンコード．US 配列の位置)から文字を引く表を持つ

/// 1 行ぶんのキー．先頭のスキャンコードから続くキーの，Shift なしと Shift ありの文字
struct Row {
    first_scan: u16,
    plain: &'static str,
    shifted: &'static str,
}

struct Layout {
    rows: &'static [Row],
}

const fn row(first_scan: u16, plain: &'static str, shifted: &'static str) -> Row {
    Row {
        first_scan,
        plain,
        shifted,
    }
}

const US: Layout = Layout {
    rows: &[
        row(0x02, "1234567890-=", "!@#$%^&*()_+"),
        row(0x10, "qwertyuiop[]", "QWERTYUIOP{}"),
        row(0x1E, "asdfghjkl;'`", "ASDFGHJKL:\"~"),
        row(0x2B, "\\zxcvbnm,./", "|ZXCVBNM<>?"),
    ],
};

const DVORAK: Layout = Layout {
    rows: &[
        row(0x02, "1234567890[]", "!@#$%^&*(){}"),
        row(0x10, "',.pyfgcrl/=", "\"<>PYFGCRL?+"),
        row(0x1E, "aoeuidhtns-`", "AOEUIDHTNS_~"),
        row(0x2B, "\\;qjkxbmwvz", "|:QJKXBMWVZ"),
    ],
};

const COLEMAK: Layout = Layout {
    rows: &[
        row(0x02, "1234567890-=", "!@#$%^&*()_+"),
        row(0x10, "qwfpgjluy;[]", "QWFPGJLUY:{}"),
        row(0x1E, "arstdhneio'`", "ARSTDHNEIO\"~"),
        row(0x2B, "\\zxcvbkm,./", "|ZXCVBKM<>?"),
    ],
};

/// 大西配列．数字の段の - のキーが / になる
const ONISHI: Layout = Layout {
    rows: &[
        row(0x02, "1234567890/=", "!@#$%^&*()?+"),
        row(0x10, "qlu,.fwryp[]", "QLU<>FWRYP{}"),
        row(0x1E, "eiao-ktnsh'`", "EIAO_KTNSH\"~"),
        row(0x2B, "\\zxcv;gdmjb", "|ZXCV:GDMJB"),
    ],
};

const COLEMAK_DH: Layout = Layout {
    rows: &[
        row(0x02, "1234567890-=", "!@#$%^&*()_+"),
        row(0x10, "qwfpbjluy;[]", "QWFPBJLUY:{}"),
        row(0x1E, "arstgmneio'`", "ARSTGMNEIO\"~"),
        row(0x2B, "\\xcdvzkh,./", "|XCDVZKH<>?"),
    ],
};

const WORKMAN: Layout = Layout {
    rows: &[
        row(0x02, "1234567890-=", "!@#$%^&*()_+"),
        row(0x10, "qdrwbjfup;[]", "QDRWBJFUP:{}"),
        row(0x1E, "ashtgyneoi'`", "ASHTGYNEOI\"~"),
        row(0x2B, "\\zxmcvkl,./", "|ZXMCVKL<>?"),
    ],
};

/// Tomisuke 配列．作者の JIS キーボードの配列図による．「/」は ろ のキー(0x73)に置き，
/// ろ のキーが無い US 配列のキーボードでは「`」のキーでも打てる
const TOMISUKE: Layout = Layout {
    rows: &[
        row(0x02, "@234567890]^", "`\"#$%&'()0}~"),
        row(0x10, "1,.-;lrdyp[\\", "!<>=+LRDYP{_"),
        row(0x1E, "aoeiugntskf/", "AOEIUGNTSKF?"),
        row(0x2B, ":xcvwqjhmbz", "*XCVWQJHMBZ"),
        row(0x73, "/", "?"),
        row(0x7D, "\\", "|"),
    ],
};

/// 設定の値(KeyboardLayout の rawValue)の表．知らない値なら None(OS の配列のまま)
fn layout(name: &str) -> Option<&'static Layout> {
    match name {
        "abc" | "us" => Some(&US),
        "dvorak" | "dvorakQwertyCommand" => Some(&DVORAK),
        "colemak" => Some(&COLEMAK),
        "onishi" => Some(&ONISHI),
        "colemakDH" => Some(&COLEMAK_DH),
        "workman" => Some(&WORKMAN),
        "tomisuke" => Some(&TOMISUKE),
        _ => None,
    }
}

/// キーの位置で打つ文字．表に無いキー(Space・テンキー・JIS 配列だけにあるキーなど)は None．
/// Caps Lock は英字にだけ効く
pub fn character(name: &str, scan: u16, shift: bool, caps_lock: bool) -> Option<char> {
    let table = layout(name)?;
    table.rows.iter().find_map(|row| {
        let index = usize::from(scan.checked_sub(row.first_scan)?);
        let plain = row.plain.chars().nth(index)?;
        let shifted = row.shifted.chars().nth(index)?;
        let upper = shift != (caps_lock && plain.is_ascii_alphabetic());
        Some(if upper { shifted } else { plain })
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    const Q: u16 = 0x10;
    const A: u16 = 0x1E;
    const Z: u16 = 0x2C;
    const MINUS: u16 = 0x0C;

    #[test]
    fn キーの位置から配列の文字を引く() {
        assert_eq!(character("us", Q, false, false), Some('q'));
        assert_eq!(character("dvorak", Q, false, false), Some('\''));
        assert_eq!(character("dvorak", A + 1, false, false), Some('o'));
        assert_eq!(character("colemak", A + 1, false, false), Some('r'));
        assert_eq!(character("dvorak", Z, false, false), Some(';'));
        assert_eq!(character("dvorak", MINUS, true, false), Some('{'));
    }

    #[test]
    fn 大西配列_colemak_dh_workman_の文字をキーの位置から引く() {
        const NUMBER_MINUS: u16 = 0x0C;
        // 大西配列: 数字の段の - のキーが / ，上段 qlu,.fwryp，中段 eiao-ktnsh，下段 zxcv;gdmjb
        assert_eq!(character("onishi", NUMBER_MINUS, false, false), Some('/'));
        assert_eq!(character("onishi", NUMBER_MINUS, true, false), Some('?'));
        assert_eq!(character("onishi", Q + 1, false, false), Some('l'));
        assert_eq!(character("onishi", Q + 3, false, false), Some(','));
        assert_eq!(character("onishi", Q + 3, true, false), Some('<'));
        assert_eq!(character("onishi", A, false, false), Some('e'));
        assert_eq!(character("onishi", A + 4, false, false), Some('-'));
        assert_eq!(character("onishi", A + 4, true, false), Some('_'));
        assert_eq!(character("onishi", Z + 4, false, false), Some(';'));
        assert_eq!(character("onishi", Z + 9, false, false), Some('b'));
        // 数字・記号のキーは US のまま
        assert_eq!(character("onishi", 0x02, false, false), Some('1'));
        assert_eq!(character("onishi", A + 10, false, false), Some('\''));
        // Colemak-DH: 上段 qwfpbjluy;，中段 arstgmneio，下段 xcdvzkh,./
        assert_eq!(character("colemakDH", Q + 4, false, false), Some('b'));
        assert_eq!(character("colemakDH", A + 4, false, false), Some('g'));
        assert_eq!(character("colemakDH", A + 5, false, false), Some('m'));
        assert_eq!(character("colemakDH", Z, false, false), Some('x'));
        assert_eq!(character("colemakDH", Z + 4, false, false), Some('z'));
        assert_eq!(character("colemakDH", Z + 6, true, false), Some('H'));
        assert_eq!(character("colemakDH", Z + 7, true, false), Some('<'));
        // Workman: 上段 qdrwbjfup;，中段 ashtgyneoi，下段 zxmcvkl,./
        assert_eq!(character("workman", Q + 1, false, false), Some('d'));
        assert_eq!(character("workman", Q + 6, false, false), Some('f'));
        assert_eq!(character("workman", A + 1, false, false), Some('s'));
        assert_eq!(character("workman", A + 9, true, false), Some('I'));
        assert_eq!(character("workman", Z + 2, false, false), Some('m'));
        assert_eq!(character("workman", Z + 6, false, false), Some('l'));
        assert_eq!(character("workman", Z + 9, true, false), Some('?'));
    }

    #[test]
    fn tomisuke_配列の文字をキーの位置から引く() {
        let typed = |scans: std::ops::Range<u16>, shift| -> String {
            scans
                .filter_map(|scan| character("tomisuke", scan, shift, false))
                .collect()
        };
        assert_eq!(typed(Q..Q + 10, false), "1,.-;lrdyp");
        assert_eq!(typed(A..A + 11, false), "aoeiugntskf");
        assert_eq!(typed(Z..Z + 10, false), "xcvwqjhmbz");
        assert_eq!(typed(Q..Q + 5, true), "!<>=+");
        assert_eq!(character("tomisuke", 0x02, false, false), Some('@'));
        // 「/」は ろ のキーと，US 配列の「`」のキー
        assert_eq!(character("tomisuke", 0x73, false, false), Some('/'));
        assert_eq!(character("tomisuke", 0x29, true, false), Some('?'));
    }

    #[test]
    fn 三つの配列も_caps_lock_は英字にだけ効く() {
        assert_eq!(character("onishi", A + 4, false, true), Some('-'));
        assert_eq!(character("onishi", Q + 3, false, true), Some(','));
        assert_eq!(character("colemakDH", Q + 9, false, true), Some(';'));
        assert_eq!(character("workman", A, false, true), Some('A'));
    }

    #[test]
    fn 作者の配列の上段・中段・下段は十キーずつで同じ文字が二度出ない() {
        for table in [&ONISHI, &COLEMAK_DH, &WORKMAN, &TOMISUKE] {
            let mut seen = std::collections::HashSet::new();
            for (index, first) in [0x10u16, 0x1E, 0x2C].into_iter().enumerate() {
                for scan in first..first + 10 {
                    let c = character_in(table, scan, false);
                    assert!(c.is_some(), "段 {index} のスキャンコード {scan:#x}");
                    assert!(seen.insert(c), "重複 {c:?}");
                }
            }
            assert_eq!(seen.len(), 30);
        }
    }

    fn character_in(table: &Layout, scan: u16, shift: bool) -> Option<char> {
        table.rows.iter().find_map(|row| {
            let index = usize::from(scan.checked_sub(row.first_scan)?);
            let set = if shift { row.shifted } else { row.plain };
            set.chars().nth(index)
        })
    }

    #[test]
    fn caps_lock_は英字にだけ効く() {
        assert_eq!(character("colemak", A, false, true), Some('A'));
        assert_eq!(character("colemak", A, true, true), Some('a'));
        assert_eq!(character("dvorak", Q, false, true), Some('\''));
    }

    #[test]
    fn os_の配列のままか表に無いキーなら引かない() {
        assert_eq!(character("system", Q, false, false), None);
        assert_eq!(character("dvorak", 0x39, false, false), None);
        assert_eq!(character("dvorak", 0x73, false, false), None);
    }

    #[test]
    fn 表の行は_shift_なしとありで同じ数() {
        for table in [
            &US,
            &DVORAK,
            &COLEMAK,
            &ONISHI,
            &COLEMAK_DH,
            &WORKMAN,
            &TOMISUKE,
        ] {
            for row in table.rows {
                assert_eq!(row.plain.chars().count(), row.shifted.chars().count());
            }
        }
    }
}
