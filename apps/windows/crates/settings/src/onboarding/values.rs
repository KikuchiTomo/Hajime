#![forbid(unsafe_code)]

//! ウィザードで選ぶ設定の値．「基本の設定」で選んだ値は章を終えるときにまとめて書き，機能の紹介では変えるたびに書く．
//! 「@」で始まる項目は，複数の値をまとめたもの(入力モードの切り替えキーとプリセットは，キー設定の表に写す)

use super::{Guide, Page, SettingKind};
use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet};

/// 入力モードの切り替えキー(無変換キーと変換キーで分けるか，1 つのキーで切り替えるか)
pub const SWITCH: &str = "@switch";
pub const SWITCH_SEPARATE: &str = "separate";
pub const SWITCH_SINGLE: &str = "single";
/// キー設定のプリセット
pub const PRESET: &str = "@keymapPreset";
const KEYMAP: &str = "keymap";
const THEME: &str = "theme";

/// 設定の値を読むインターフェース(SettingsModel を渡す．テストでは表を渡す)
pub trait Read {
    fn value(&self, path: &str) -> Option<&Value>;
    fn default_value(&self, path: &str) -> Option<&Value>;
}

impl<S: crate::store::SettingsStore> Read for crate::model::SettingsModel<S> {
    fn value(&self, path: &str) -> Option<&Value> {
        crate::model::SettingsModel::value(self, path)
    }

    fn default_value(&self, path: &str) -> Option<&Value> {
        crate::model::SettingsModel::default_value(self, path)
    }
}

/// 今の日時(年・月・日)．日付の見本に使う
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Today {
    pub year: u16,
    pub month: u16,
    pub day: u16,
}

#[derive(Debug, Clone, Default)]
pub struct Values {
    /// 選んだが，まだ書いていない値(基本の設定)
    pending: BTreeMap<String, Value>,
    /// 勧める値のうち，利用者がまだ選んでいないもの(製品の既定には無い，切り替えキーの割り当て)．
    /// 基本の設定を最後まで進んだときと「推奨設定で開始」だけで書き，途中で終えたら書かない
    suggested: BTreeMap<String, Value>,
    /// ウィザードで触れた項目(仮に見せる値を使わない)
    touched: BTreeSet<String>,
    /// 今のキー設定の表と同じプリセット．どれとも違えば None(読むのに時間がかかるので，呼ぶ側が調べて入れる)
    pub preset: Option<String>,
    pub today: Today,
}

impl Values {
    pub fn new(today: Today) -> Self {
        Self {
            today,
            ..Self::default()
        }
    }

    /// 今の値(まだ書いていなければ選んだ値)
    pub fn current(&self, read: &dyn Read, name: &str) -> Option<Value> {
        if let Some(value) = self.pending.get(name).or(self.suggested.get(name)) {
            return Some(value.clone());
        }
        match name {
            SWITCH => Some(json!(if uses_separate_keys(read.value(KEYMAP)) {
                SWITCH_SEPARATE
            } else {
                SWITCH_SINGLE
            })),
            PRESET => self.preset.as_ref().map(|preset| json!(preset)),
            name => read.value(name).cloned(),
        }
    }

    /// 勧める値．切り替えキーは分ける割り当て(製品の既定の表には無い)，ほかは製品の既定(DefaultSettings)
    pub fn recommended_value(read: &dyn Read, name: &str) -> Option<Value> {
        match name {
            SWITCH => Some(json!(SWITCH_SEPARATE)),
            PRESET => None,
            name => read.default_value(name).cloned(),
        }
    }

    /// 勧める値が，製品の既定ではないか(選択肢に「既定」ではなく「推奨」と付ける)
    pub fn is_only_recommended(name: &str) -> bool {
        name == SWITCH
    }

    /// 見本で使う値．既定がオフの機能は，設定に触れるまでページの show の値を仮に見せる
    pub fn shown(&self, read: &dyn Read, page: &Page, name: &str) -> Option<Value> {
        let today = self.today;
        match name {
            "@os" => return Some(json!(if cfg!(windows) { "win" } else { "linux" })),
            "@dateSlash" => {
                return Some(json!(format!(
                    "{}/{:02}/{:02}",
                    today.year, today.month, today.day
                )))
            }
            "@dateHyphen" => {
                return Some(json!(format!(
                    "{}-{:02}-{:02}",
                    today.year, today.month, today.day
                )))
            }
            "@dateKanji" => {
                return Some(json!(format!(
                    "{}年{}月{}日",
                    today.year, today.month, today.day
                )))
            }
            _ => {}
        }
        match page.show.get(name) {
            Some(value) if !self.touched.contains(name) => Some(value.clone()),
            _ => self.current(read, name),
        }
    }

    /// 仮の値で見せているか(「設定がオンの場合の動作」と添える)
    pub fn is_assumed(&self, read: &dyn Read, page: &Page) -> bool {
        page.show.iter().any(|(name, value)| {
            !self.touched.contains(name) && self.current(read, name).as_ref() != Some(value)
        })
    }

    /// 選んで，あとでまとめて書く(基本の設定)
    pub fn choose(&mut self, name: &str, value: Value) {
        self.suggested.remove(name);
        self.touched.insert(name.into());
        self.pending.insert(name.into(), value);
    }

    /// 勧める値を選んだ状態で見せる(まだ書かない)
    pub fn suggest(&mut self, name: &str, value: Value) {
        self.suggested.insert(name.into(), value);
    }

    /// 基本の設定を最後まで進んだので，見せていた勧める値も選んだことにする
    pub fn accept_suggested(&mut self) {
        for (name, value) in std::mem::take(&mut self.suggested) {
            self.pending.entry(name).or_insert(value);
        }
    }

    /// すぐに書く(機能の紹介)ための値．書けたら呼ぶ側が touch する
    pub fn changes_for(read: &dyn Read, name: &str, value: &Value) -> Vec<(String, Value)> {
        let mut changes = match name {
            SWITCH => vec![(
                KEYMAP.to_string(),
                with_switch(read.value(KEYMAP), value.as_str() == Some(SWITCH_SEPARATE)),
            )],
            // テーマを選んだらカスタムテーマを外す
            THEME => vec![
                (THEME.to_string(), value.clone()),
                (crate::themes::ACTIVE.to_string(), Value::Null),
            ],
            name => vec![(name.to_string(), value.clone())],
        };
        changes.retain(|(path, value)| match read.value(path) {
            Some(current) => !crate::model::same(current, value),
            None => !value.is_null(),
        });
        changes
    }

    pub fn touch(&mut self, name: &str) {
        self.touched.insert(name.into());
    }

    /// まだ書いていない値を，設定の項目の値にする．今の値と同じものは含めない
    pub fn pending_changes(&self, read: &dyn Read) -> Vec<(String, Value)> {
        self.pending
            .iter()
            .flat_map(|(name, value)| Self::changes_for(read, name, value))
            .collect()
    }

    /// カスタムテーマを使っていて，まだどのテーマも選んでいないか
    pub fn keeps_custom_theme(&self, read: &dyn Read) -> bool {
        !self.pending.contains_key(THEME)
            && read
                .value(crate::themes::ACTIVE)
                .and_then(Value::as_str)
                .is_some_and(|id| !id.is_empty())
    }

    /// 書き終えた
    pub fn saved(&mut self) {
        self.pending.clear();
    }

    /// 「推奨設定で開始」: 基本の設定の項目をすべて勧める値にする
    pub fn choose_recommended(&mut self, read: &dyn Read, guide: &Guide) {
        for page in &guide.pages[guide.chapter_pages(0)] {
            for name in &page.set {
                if let Some(value) = Self::recommended_value(read, name) {
                    self.choose(name, value);
                }
            }
        }
    }

    /// 選択肢か数の値を 1 つ先か前にした値．端ではそのまま(None)
    pub fn stepped(
        &self,
        read: &dyn Read,
        guide: &Guide,
        name: &str,
        forward: bool,
    ) -> Option<Value> {
        let setting = guide.settings.get(name)?;
        let current = self.current(read, name);
        match setting.kind {
            SettingKind::Pick => {
                let position = setting
                    .options
                    .iter()
                    .position(|option| current.as_ref() == Some(&json!(option.value)));
                let next = match position {
                    None => 0,
                    Some(index) if forward => index + 1,
                    Some(index) => index.checked_sub(1)?,
                };
                setting.options.get(next).map(|option| json!(option.value))
            }
            SettingKind::Num => {
                let current = current
                    .and_then(|value| value.as_f64())
                    .unwrap_or(setting.min);
                let moved = current + if forward { setting.step } else { -setting.step };
                let next = setting.snapped(moved);
                ((next - current).abs() > f64::EPSILON).then(|| crate::model::number(next))
            }
            _ => None,
        }
    }
}

/// 無変換キー・変換キーで分けるときに足す行(状態を書いた行は いつでも の行に勝つ．
/// 半角/全角キーの行は残すので，どちらの使い方でも半角/全角キーで切り替えられる)
const SEPARATE_ROWS: [(&str, &str, &str); 2] = [
    ("idle", "Muhenkan", "directMode"),
    ("direct", "Henkan", "japaneseMode"),
];

fn is_separate_row(row: &Value, (state, key, command): (&str, &str, &str)) -> bool {
    row.get("state").and_then(Value::as_str) == Some(state)
        && row.get("key").and_then(Value::as_str) == Some(key)
        && row.get("command").and_then(Value::as_str) == Some(command)
}

/// キー設定の表に，無変換キー・変換キーで分ける行があるか
pub fn uses_separate_keys(keymap: Option<&Value>) -> bool {
    let rows = keymap.and_then(Value::as_array);
    SEPARATE_ROWS
        .iter()
        .all(|wanted| rows.is_some_and(|rows| rows.iter().any(|row| is_separate_row(row, *wanted))))
}

/// キー設定の表から分ける行を外し，separate なら表の最後に足す(ほかの行は変えない)
pub fn with_switch(keymap: Option<&Value>, separate: bool) -> Value {
    let mut rows: Vec<Value> = keymap
        .and_then(Value::as_array)
        .cloned()
        .unwrap_or_default()
        .into_iter()
        .filter(|row| {
            !SEPARATE_ROWS
                .iter()
                .any(|wanted| is_separate_row(row, *wanted))
        })
        .collect();
    if separate {
        rows.extend(
            SEPARATE_ROWS.iter().map(
                |(state, key, command)| json!({"state": state, "key": key, "command": command}),
            ),
        );
    }
    Value::Array(rows)
}

/// UNIX 時刻(秒)を UTC の年・月・日・時・分・秒にする
pub fn utc_fields(seconds: u64) -> [u16; 6] {
    let days = (seconds / 86_400) as i64 + 719_468;
    let rest = seconds % 86_400;
    let era = days.div_euclid(146_097);
    let of_era = days - era * 146_097;
    let year_of_era = (of_era - of_era / 1460 + of_era / 36_524 - of_era / 146_096) / 365;
    let of_year = of_era - (365 * year_of_era + year_of_era / 4 - year_of_era / 100);
    let shifted = (5 * of_year + 2) / 153;
    let day = of_year - (153 * shifted + 2) / 5 + 1;
    let month = if shifted < 10 {
        shifted + 3
    } else {
        shifted - 9
    };
    let year = year_of_era + era * 400 + i64::from(month <= 2);
    [
        year as u16,
        month as u16,
        day as u16,
        (rest / 3600) as u16,
        (rest / 60 % 60) as u16,
        (rest % 60) as u16,
    ]
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashMap;

    struct Table {
        current: HashMap<&'static str, Value>,
        defaults: HashMap<&'static str, Value>,
    }

    impl Read for Table {
        fn value(&self, path: &str) -> Option<&Value> {
            self.current.get(path)
        }

        fn default_value(&self, path: &str) -> Option<&Value> {
            self.defaults.get(path)
        }
    }

    fn table() -> Table {
        let enter = json!([{"state": "anywhere", "key": "Enter", "command": "commit"}]);
        Table {
            current: HashMap::from([
                ("inputStyle", json!("kana")),
                ("liveConversion", json!(false)),
                ("theme", json!("washi")),
                ("customThemeID", json!("mine")),
                ("checksForUpdates", json!(false)),
                ("candidateFontSize", json!(15)),
                ("rereading", json!(false)),
                ("keymap", enter.clone()),
            ]),
            defaults: HashMap::from([
                ("inputStyle", json!("romaji")),
                ("liveConversion", json!(true)),
                ("candidatePresentation", json!("automatic")),
                ("theme", json!("automatic")),
                ("checksForUpdates", json!(false)),
                ("keymap", enter),
            ]),
        }
    }

    #[test]
    fn 選んだ値はまとめて書くまで残し_同じ値は書かない() {
        let read = table();
        let mut values = Values::default();
        values.choose("inputStyle", json!("kana"));
        assert!(values.pending_changes(&read).is_empty());
        values.choose("inputStyle", json!("romaji"));
        assert_eq!(values.current(&read, "inputStyle"), Some(json!("romaji")));
        assert_eq!(
            values.pending_changes(&read),
            [("inputStyle".to_string(), json!("romaji"))]
        );
        values.saved();
        assert_eq!(values.current(&read, "inputStyle"), Some(json!("kana")));
    }

    #[test]
    fn テーマを選ぶとカスタムテーマを外す() {
        let changes = Values::changes_for(&table(), "theme", &json!("neon"));
        assert!(changes.contains(&("theme".to_string(), json!("neon"))));
        assert!(changes.contains(&("customThemeID".to_string(), Value::Null)));
        // 同じテーマを選び直しても，カスタムテーマは外す
        let same = Values::changes_for(&table(), "theme", &json!("washi"));
        assert_eq!(same, [("customThemeID".to_string(), Value::Null)]);
    }

    #[test]
    fn 切り替えキーはキー設定の表の行に写す() {
        let read = table();
        let mut values = Values::default();
        assert_eq!(values.current(&read, SWITCH), Some(json!(SWITCH_SINGLE)));
        values.choose(SWITCH, json!(SWITCH_SEPARATE));
        let changes = values.pending_changes(&read);
        let (path, keymap) = &changes[0];
        assert_eq!(path, "keymap");
        assert_eq!(keymap.as_array().unwrap().len(), 3);
        assert!(uses_separate_keys(Some(keymap)));
        // 2 度足しても重ならず，外すと元の表に戻る
        assert_eq!(&with_switch(Some(keymap), true), keymap);
        assert_eq!(with_switch(Some(keymap), false), read.current["keymap"]);
    }

    #[test]
    fn 勧める値は最後まで進んだときだけ書く() {
        let read = table();
        let mut values = Values::default();
        values.suggest(SWITCH, json!(SWITCH_SEPARATE));
        // 選んだ状態で見せるが，途中で終えたら書かない
        assert_eq!(values.current(&read, SWITCH), Some(json!(SWITCH_SEPARATE)));
        assert!(values.pending_changes(&read).is_empty());
        let mut finished = values.clone();
        finished.accept_suggested();
        assert_eq!(finished.pending_changes(&read)[0].0, "keymap");
        // 利用者が選んだ値は，勧める値より優先する
        values.choose(SWITCH, json!(SWITCH_SINGLE));
        values.accept_suggested();
        assert!(values.pending_changes(&read).is_empty());
    }

    #[test]
    fn 推奨設定は基本の設定の_6_項目を勧める値にする() {
        let read = table();
        let guide = Guide::load().unwrap();
        let mut values = Values::default();
        values.choose_recommended(&read, &guide);
        let paths: Vec<String> = values
            .pending_changes(&read)
            .into_iter()
            .map(|(path, _)| path)
            .collect();
        for path in ["inputStyle", "liveConversion", "theme", "keymap"] {
            assert!(paths.iter().any(|found| found == path), "{path}");
        }
        assert!(!paths.iter().any(|path| path == "checksForUpdates"));
        assert_eq!(values.pending.len(), 6);
    }

    #[test]
    fn 既定がオフの機能は触れるまでオンの動作を見せる() {
        let read = table();
        let guide = Guide::load().unwrap();
        let page = &guide.pages[guide.page_index("reread").unwrap()];
        let mut values = Values::default();
        assert_eq!(values.shown(&read, page, "rereading"), Some(json!(true)));
        assert!(values.is_assumed(&read, page));
        values.touch("rereading");
        assert_eq!(values.shown(&read, page, "rereading"), Some(json!(false)));
        assert!(!values.is_assumed(&read, page));
    }

    #[test]
    fn 選択肢と数を_1_つずつ動かし_端で止める() {
        let read = table();
        let guide = Guide::load().unwrap();
        let values = Values::default();
        let step = |name: &str, forward| values.stepped(&read, &guide, name, forward);
        assert_eq!(step("inputStyle", false), Some(json!("romaji")));
        assert_eq!(step("inputStyle", true), Some(json!("english")));
        assert_eq!(step("candidateFontSize", true), Some(json!(16)));
        let mut values = Values::default();
        values.choose("candidateFontSize", json!(24));
        assert_eq!(
            values.stepped(&read, &guide, "candidateFontSize", true),
            None
        );
    }

    #[test]
    fn 日付を見本の形にする() {
        let read = table();
        let guide = Guide::load().unwrap();
        let values = Values {
            today: Today {
                year: 2026,
                month: 1,
                day: 5,
            },
            ..Values::default()
        };
        let shown = |name: &str| values.shown(&read, &guide.pages[0], name).unwrap();
        assert_eq!(shown("@dateSlash"), "2026/01/05");
        assert_eq!(shown("@dateHyphen"), "2026-01-05");
        assert_eq!(shown("@dateKanji"), "2026年1月5日");
        assert_eq!(utc_fields(1_793_145_600), [2026, 10, 28, 0, 0, 0]);
        assert_eq!(utc_fields(951_782_400), [2000, 2, 29, 0, 0, 0]);
    }
}
