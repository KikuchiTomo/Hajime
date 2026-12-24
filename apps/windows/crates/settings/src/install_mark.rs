#![forbid(unsafe_code)]

//! 入れ直したことを見分ける印(R-39)．
//!
//! 「初期設定を済ませた」などの利用者ごとの印は，設定と同じく，アンインストールしても残る．それだけを見ると，入れ直しても初期設定が出ない．
//! そこで，初めて入れたとき(アンインストールしてから入れたときも)に，インストーラーとパッケージが新しい番号を書き，利用者ごとの印の名前に付ける．
//! 番号は，上書きの更新では変わらず，アンインストールで消える．番号を書かない版から更新したときは番号が無く，前の印をそのまま使う

/// Windows のインストーラーが，番号を書かない版からの更新で書く値(apps/windows/installer/hajime.wxs)
const UPGRADED: &str = "upgraded";
/// 番号に使う字の数の上限
const MAX_LENGTH: usize = 32;

/// 書いてある値から番号を得る．英数字だけを使う(日付と時刻の区切りは地域で変わる)．番号が無いか，更新で入れた版なら None
fn number(written: Option<&str>) -> Option<String> {
    let written = written?.trim();
    if written == UPGRADED {
        return None;
    }
    let number: String = written
        .chars()
        .filter(char::is_ascii_alphanumeric)
        .take(MAX_LENGTH)
        .collect();
    (!number.is_empty()).then_some(number)
}

/// 利用者ごとの印 name の，この入れ方での名前
pub fn name_for(name: &str, written: Option<&str>) -> String {
    number(written).map_or_else(|| name.to_string(), |number| format!("{name}.{number}"))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn 入れ直すと印の名前が変わる() {
        let first = name_for("SetupCompleted", Some("2026/12/24 13:40:12"));
        assert_eq!(first, "SetupCompleted.20261224134012");
        assert_ne!(
            first,
            name_for("SetupCompleted", Some("2026/12/25 9:00:00"))
        );
    }

    #[test]
    fn 番号の無い版と更新で入れた版では前の印を使う() {
        for written in [None, Some(""), Some("  "), Some("upgraded"), Some("//")] {
            assert_eq!(name_for("SetupCompleted", written), "SetupCompleted");
        }
    }

    #[test]
    fn 長い値は切り詰める() {
        assert_eq!(name_for("A", Some(&"1".repeat(400))).len(), 2 + MAX_LENGTH);
    }
}
