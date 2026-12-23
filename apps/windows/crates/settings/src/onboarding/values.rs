#![forbid(unsafe_code)]

//! ウィザードで選ぶ設定の値．「基本の設定」で選んだ値は章を終えるときにまとめて書き，機能の紹介では変えるたびに書く．
//! 「@」で始まる項目は，複数の値をまとめたもの(入力モードの切り替えキーとプリセットは，キー設定の表に写す)

use super::{Guide, Page, SettingKind};
use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet};

/// 入力モードの切り替えキー．値は SWITCH_… のどれか
pub const SWITCH: &str = "@switch";
/// 無変換キーで英数入力，変換キーで日本語入力
pub const SWITCH_SEPARATE: &str = "separate";
/// 半角/全角キーだけ(ほかの切り替え方でも使える)
pub const SWITCH_SINGLE: &str = "single";
/// 左 Alt キーで英数入力，右 Alt キーで日本語入力
pub const SWITCH_ALT: &str = "alt";
pub const SWITCH_CTRL_SPACE: &str = "ctrlSpace";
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
    /// ウィザードで触れた項目(仮に見せる値を使わない)
    touched: BTreeSet<String>,
    /// 今のキー設定の表と同じプリセット．どれとも違えば None(読むのに時間がかかるので，呼ぶ側が調べて入れる)
    pub preset: Option<String>,
    pub today: Today,
    /// 書式と，その今の値(エンジンに求めてもらい，呼ぶ側が入れる)
    pub templates: BTreeMap<String, String>,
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
        if let Some(value) = self.pending.get(name) {
            return Some(value.clone());
        }
        match name {
            SWITCH => Some(json!(switch_style(read.value(KEYMAP)))),
            PRESET => self.preset.as_ref().map(|preset| json!(preset)),
            name => read.value(name).cloned(),
        }
    }

    /// 製品の既定(core の DefaultSettings)．「推奨設定で開始」で選び，選択肢に「既定」と付ける
    pub fn default_value(read: &dyn Read, name: &str) -> Option<Value> {
        match name {
            SWITCH => Some(json!(switch_style(read.default_value(KEYMAP)))),
            PRESET => None,
            name => read.default_value(name).cloned(),
        }
    }

    /// 見本で使う値．既定がオフの機能は，設定に触れるまでページの show の値を仮に見せる
    pub fn shown(&self, read: &dyn Read, page: &Page, name: &str) -> Option<Value> {
        let today = self.today;
        if let Some(template) = name.strip_prefix(super::player::TEMPLATE) {
            return self.templates.get(template).map(|text| json!(text));
        }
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
        self.touched.insert(name.into());
        self.pending.insert(name.into(), value);
    }

    /// すぐに書く(機能の紹介)ための値．書けたら呼ぶ側が touch する
    pub fn changes_for(read: &dyn Read, name: &str, value: &Value) -> Vec<(String, Value)> {
        let mut changes = match name {
            SWITCH => vec![(
                KEYMAP.to_string(),
                with_switch(read.value(KEYMAP), value.as_str().unwrap_or(SWITCH_SINGLE)),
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

    /// 「推奨設定で開始」: 基本の設定の項目をすべて製品の既定にする．switch があれば，切り替えキーだけはそれにする
    pub fn choose_recommended(&mut self, read: &dyn Read, guide: &Guide, switch: Option<&str>) {
        for page in &guide.pages[guide.chapter_pages(0)] {
            for name in &page.set {
                if let Some(value) = Self::default_value(read, name) {
                    self.choose(name, value);
                }
            }
        }
        if let Some(switch) = switch {
            self.choose(SWITCH, json!(switch));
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

/// キー設定の表の行(状態・キー・操作)
type KeyRow = (&'static str, &'static str, &'static str);

/// 切り替え方ごとの行．無変換キー・変換キーの行は，core の標準の表(KeymapPreset.standardPlatformRows)にもある．
/// 状態を書いた行は「いつでも」の行に勝つので，プリセットが入力中や変換中の Ctrl+Space に別の操作を割り当てていれば，それが残る．
/// 半角/全角キーの行は変えないので，どの切り替え方でも半角/全角キーを使える
const SWITCH_ROWS: [(&str, &[KeyRow]); 3] = [
    (
        SWITCH_SEPARATE,
        &[
            ("idle", "Muhenkan", "directMode"),
            ("direct", "Henkan", "japaneseMode"),
        ],
    ),
    (
        SWITCH_ALT,
        &[
            ("idle", "LeftAlt", "directMode"),
            ("direct", "RightAlt", "japaneseMode"),
        ],
    ),
    (
        SWITCH_CTRL_SPACE,
        &[("anywhere", "Ctrl Space", "toggleMode")],
    ),
];

fn is_row(row: &Value, (state, key, command): KeyRow) -> bool {
    let is = |name: &str, wanted: &str| row.get(name).and_then(Value::as_str) == Some(wanted);
    is("state", state) && is("key", key) && is("command", command)
}

/// キー設定の表の，入力モードの切り替え方
pub fn switch_style(keymap: Option<&Value>) -> &'static str {
    let rows = keymap.and_then(Value::as_array);
    let has = |wanted| rows.is_some_and(|rows| rows.iter().any(|row| is_row(row, wanted)));
    SWITCH_ROWS
        .iter()
        .find(|(_, wanted)| wanted.iter().all(|wanted| has(*wanted)))
        .map_or(SWITCH_SINGLE, |(style, _)| style)
}

/// キー設定の表を style の切り替え方にする．ほかの切り替え方の行を外し，style の行を最後に足す(切り替えのほかの行は変えない)
pub fn with_switch(keymap: Option<&Value>, style: &str) -> Value {
    let mut rows: Vec<Value> = keymap
        .and_then(Value::as_array)
        .cloned()
        .unwrap_or_default();
    rows.retain(|row| {
        !SWITCH_ROWS
            .iter()
            .flat_map(|(_, wanted)| wanted.iter())
            .any(|wanted| is_row(row, *wanted))
    });
    rows.extend(
        SWITCH_ROWS
            .iter()
            .filter(|(name, _)| *name == style)
            .flat_map(|(_, rows)| rows.iter())
            .map(|(state, key, command)| json!({"state": state, "key": key, "command": command})),
    );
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
                ("keymap", with_switch(Some(&enter), SWITCH_SEPARATE)),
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
        assert_eq!(switch_style(Some(keymap)), SWITCH_SEPARATE);
        // 2 度足しても重ならず，外すと元の表に戻る
        assert_eq!(&with_switch(Some(keymap), SWITCH_SEPARATE), keymap);
        assert_eq!(
            with_switch(Some(keymap), SWITCH_SINGLE),
            read.current["keymap"]
        );
        // 選び直すと，前の切り替え方の行は外れる
        for (style, count) in [(SWITCH_ALT, 3), (SWITCH_CTRL_SPACE, 2)] {
            let changed = with_switch(Some(keymap), style);
            assert_eq!(switch_style(Some(&changed)), style);
            assert_eq!(changed.as_array().unwrap().len(), count);
        }
    }

    #[test]
    fn 推奨設定は基本の設定の_6_項目を製品の既定にする() {
        let read = table();
        let guide = Guide::load().unwrap();
        let mut values = Values::default();
        values.choose_recommended(&read, &guide, None);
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

    /// 切り替えキーの「既定」の印は，製品の標準のキー設定の表に合わせる
    #[test]
    fn 切り替えキーの既定は標準の表と同じ() {
        let sample: Value =
            serde_json::from_str(include_str!("../../fixtures/sample.json")).unwrap();
        assert_eq!(
            switch_style(sample["defaults"].get(KEYMAP)),
            SWITCH_SEPARATE
        );
        assert_eq!(
            Values::default_value(&table(), SWITCH),
            Some(json!(SWITCH_SEPARATE))
        );
    }
}
