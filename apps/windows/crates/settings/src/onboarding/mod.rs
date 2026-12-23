#![forbid(unsafe_code)]

//! 初期設定ウィザードのデータ(章・ページ・場面・文・設定の割り当て)．design/onboarding/pages.json を埋め込んで読む．
//! macOS も同じファイルから作ったものを読む(HajimeDomain/Onboarding)．書き方は tools/onboarding/generate.py を参照．
//! 場面をコマの並びにするのは player

pub mod lines;
pub mod panel;
pub mod player;
pub mod values;

use serde::Deserialize;
use serde_json::{Map, Value};
use std::collections::BTreeMap;

const SOURCE: &str = include_str!("../../../../../../design/onboarding/pages.json");

#[derive(Debug, Clone, PartialEq, Deserialize)]
pub struct Guide {
    pub ui: Texts,
    /// 最初のページに並べる，基本の設定の項目
    pub overview: Vec<Overview>,
    /// キーの名前．OS ごとの名前が無ければ common，それも無ければそのまま出す
    pub keys: BTreeMap<String, BTreeMap<String, String>>,
    pub panel: PanelTexts,
    /// 設定の画面のページの識別子(--page に渡す名前．3 つの OS で同じ)と，画面に出す名前．ページを分け直したときは，この表だけを直す
    pub places: BTreeMap<String, String>,
    pub chapters: Vec<Chapter>,
    pub settings: BTreeMap<String, Setting>,
    pub pages: Vec<Page>,
}

/// ボタンや見出しの文
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Texts {
    pub window_title: String,
    pub list: String,
    pub close: String,
    pub skip_chapter: String,
    pub finish: String,
    pub back: String,
    pub next: String,
    pub next_chapter: String,
    pub start: String,
    pub see_tour: String,
    pub from_first: String,
    pub resume: String,
    pub tour_place: String,
    pub details: String,
    pub operations: String,
    pub related: String,
    pub is_default: String,
    pub is_recommended: String,
    pub edit_in: String,
    pub pages: String,
    pub seen: String,
    /// 基本の設定の，控えめなボタン(ここで終える)
    pub later: String,
    /// 推奨の選択肢に付けるタグ
    pub recommended: String,
    /// 設定の画面で編集する行のボタン
    pub edit: String,
    /// 入力ソースに無いときに出すボタンと，その説明
    pub add_input: String,
    pub add_input_note: String,
    pub add_input_failed: String,
    pub input_added: String,
    pub input_needs_login: String,
    /// %@ は OS の切り替えのキー
    pub input_switch: String,
    pub as_on: String,
    /// %@ は選択肢の名前
    pub as_chosen: String,
    pub play: String,
    pub keys: String,
    #[serde(rename = "try")]
    pub try_input: String,
    pub again: String,
    pub press_key: String,
    pub type_keys: String,
    pub example: String,
    pub copy: String,
    pub copied: String,
    pub new_document: String,
    pub scene: String,
    pub demo: String,
    pub loading: String,
    /// 設定を読むまで押せないものに添える．読み上げだけに使う
    pub preparing: String,
    pub save_failed: String,
}

/// 見本の候補のウィンドウに入れる文(macOS は本物の候補と同じ名前を core から取る)
#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
pub struct PanelTexts {
    /// 一覧の上の文字種
    pub variants: Vec<String>,
    /// ツリー表示の先の枝(意味・連想・マクロ)
    pub stations: Vec<String>,
    /// 製品に部品の無い絵(キーボード・同期など)の中の名前
    pub labels: BTreeMap<String, String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
pub struct Overview {
    pub page: String,
    pub label: String,
    pub note: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
pub struct Chapter {
    pub id: String,
    pub name: String,
    /// 舞台の背景の色(tokens の onboarding の色の名前)
    pub color: String,
}

/// OS で違うことのある文
#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
#[serde(untagged)]
pub enum Label {
    Same(String),
    ByOs { mac: String, win: String },
}

impl Label {
    /// Windows と Linux の文
    pub fn text(&self) -> &str {
        match self {
            Label::Same(text) | Label::ByOs { win: text, .. } => text,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum SettingKind {
    Toggle,
    Pick,
    Num,
    /// 設定の画面の一覧で編集する
    List,
    /// 値を見せるだけ
    Note,
}

/// 設定の 1 項目．値の範囲と名前は設定の画面と同じ(tests で確かめる)
#[derive(Debug, Clone, PartialEq, Deserialize)]
pub struct Setting {
    pub kind: SettingKind,
    pub label: String,
    #[serde(default)]
    pub options: Vec<SettingOption>,
    /// キーボードによって出す選択肢(offer で options に入れる)
    #[serde(default)]
    pub extra: Vec<SettingOption>,
    #[serde(default)]
    pub min: f64,
    #[serde(default)]
    pub max: f64,
    #[serde(default)]
    pub step: f64,
    /// 値の 100 倍を出す(0.8 は「80 %」)
    #[serde(default)]
    pub percent: bool,
    #[serde(default)]
    pub unit: String,
    /// 0 のときに数の代わりに出す文
    pub zero: Option<String>,
    /// 一覧を編集する設定の画面のページ(places の名前)
    #[serde(rename = "where")]
    pub place: Option<String>,
}

impl Setting {
    /// 刻みに合わせ，範囲に収めた値(0.30000000000000004 のような端数は落とす)
    pub fn snapped(&self, value: f64) -> f64 {
        let step = if self.step > 0.0 { self.step } else { 1.0 };
        let steps = ((value.clamp(self.min, self.max) - self.min) / step).round();
        let snapped = (self.min + steps * step).clamp(self.min, self.max);
        (snapped * 1000.0).round() / 1000.0
    }

    /// 数の値に添えて出す文(「0.4 秒」「オフ」「100 %」)
    pub fn number_text(&self, value: f64) -> String {
        if value == 0.0 {
            if let Some(zero) = &self.zero {
                return zero.clone();
            }
        }
        let shown = if self.percent { value * 100.0 } else { value };
        let digits = usize::from(!self.percent && self.step.fract() != 0.0);
        format!("{shown:.digits$} {}", self.unit)
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
pub struct SettingOption {
    pub value: String,
    pub label: Label,
    pub note: Option<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum PageKind {
    Welcome,
    /// 基本の設定の終わり
    Ready,
    /// 機能の紹介の章の一覧
    Contents,
    /// 機能の紹介の終わり
    End,
}

/// 入力欄の見せ方
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Look {
    #[default]
    Plain,
    Doc,
    Chat,
    App,
    Term,
}

#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Page {
    pub id: String,
    pub chapter: String,
    pub title: String,
    /// 何のページか．画面には出さず，読み上げに使う
    pub body: String,
    /// 画面に出す文．通信のように，選ぶ前に知らせる必要があることだけ
    pub notice: Option<String>,
    pub kind: Option<PageKind>,
    #[serde(default)]
    pub look: Look,
    /// 入力欄の上に出す，相手の発言
    pub bubble: Option<String>,
    pub app: Option<String>,
    #[serde(default)]
    pub set: Vec<String>,
    /// set の選択肢をカードで並べる
    #[serde(default)]
    pub cards: bool,
    #[serde(default)]
    pub more: Vec<String>,
    /// 編集する設定の画面のページ(places の名前)
    pub link: Option<String>,
    #[serde(default)]
    pub show: Map<String, Value>,
    #[serde(default)]
    pub os: BTreeMap<String, String>,
    #[serde(default)]
    pub ops: Vec<Operation>,
    #[serde(default)]
    pub see: Vec<String>,
    /// 機能が働く OS(mac・win・linux)．空なら，どの OS にも出す
    #[serde(default)]
    pub only: Vec<String>,
    #[serde(rename = "try")]
    pub try_input: Option<TryInput>,
    /// 一覧で書いた候補をツリー表示に置きかえない
    #[serde(default)]
    pub keep_list: bool,
    pub grid: Option<Grid>,
    #[serde(default)]
    pub vars: BTreeMap<String, Variable>,
    pub scenes: Vec<Scene>,
}

#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
pub struct Operation {
    pub key: String,
    pub text: String,
}

/// 試し入力の例と，試すこと
#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
pub struct TryInput {
    pub input: String,
    pub text: String,
}

/// 表に並べる候補
#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
pub struct Grid {
    #[serde(rename = "a")]
    pub entries: Vec<String>,
    pub total: u32,
}

/// 設定の値で変わる文字やウィンドウ
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(untagged)]
pub enum Variable {
    Map {
        of: String,
        map: Map<String, Value>,
    },
    Fixed {
        value: Value,
    },
    /// 単語や変換マクロの書式(「日報 {date}」)を，今の値にしたもの
    Template {
        template: String,
    },
}

#[derive(Debug, Clone, PartialEq, Deserialize)]
pub struct Scene {
    #[serde(default)]
    pub when: Map<String, Value>,
    pub steps: Vec<Map<String, Value>>,
}

impl Guide {
    pub fn load() -> Result<Self, serde_json::Error> {
        #[derive(Deserialize)]
        struct Table {
            places: BTreeMap<String, String>,
        }
        // 文の中の {{place.名前}} を，設定の画面のページの名前にする(macOS は作るときに置きかえる)
        let table: Table = serde_json::from_str(SOURCE)?;
        let mut source = SOURCE.to_string();
        for (name, title) in &table.places {
            source = source.replace(&format!("{{{{place.{name}}}}}"), title);
        }
        serde_json::from_str(&source)
    }

    /// この OS で働く機能のページだけにする
    pub fn limit(&mut self, os: &str) {
        self.pages
            .retain(|page| page.only.is_empty() || page.only.iter().any(|only| only == os));
        let shown: Vec<String> = self.pages.iter().map(|page| page.id.clone()).collect();
        for page in &mut self.pages {
            page.see.retain(|id| shown.contains(id));
        }
    }

    /// name の選択肢を，values の順の，values にあるものだけにする
    pub fn offer(&mut self, name: &str, values: &[&str]) {
        let Some(setting) = self.settings.get_mut(name) else {
            return;
        };
        let all: Vec<SettingOption> = setting
            .options
            .iter()
            .chain(&setting.extra)
            .cloned()
            .collect();
        setting.options = values
            .iter()
            .filter_map(|value| all.iter().find(|option| option.value == *value).cloned())
            .collect();
    }

    pub fn page_index(&self, id: &str) -> Option<usize> {
        self.pages.iter().position(|page| page.id == id)
    }

    /// index のページの章の番号
    pub fn chapter_of(&self, index: usize) -> usize {
        self.pages
            .get(index)
            .and_then(|page| {
                self.chapters
                    .iter()
                    .position(|chapter| chapter.id == page.chapter)
            })
            .unwrap_or(0)
    }

    /// 機能の紹介の章の一覧のページ
    pub fn contents(&self) -> Option<usize> {
        self.pages
            .iter()
            .position(|page| page.kind == Some(PageKind::Contents))
    }

    /// 章のページの番号の範囲(ページは章の順に並ぶ)
    pub fn chapter_pages(&self, chapter: usize) -> std::ops::Range<usize> {
        let Some(id) = self.chapters.get(chapter).map(|chapter| &chapter.id) else {
            return 0..0;
        };
        let start = self
            .pages
            .iter()
            .position(|page| page.chapter == *id)
            .unwrap_or(0);
        let count = self.pages.iter().filter(|page| page.chapter == *id).count();
        start..start + count
    }

    /// 文の中のキーの書き方({Ctrl+Opt+E})を，画面に出す名前(Ctrl+Alt+E)にする．
    /// 単語の書式({date})のような，+ の無い {} はそのまま残す
    pub fn plain(&self, text: &str) -> String {
        let mut out = String::new();
        let mut rest = text;
        while let Some(start) = rest.find('{') {
            let Some(length) = rest[start..].find('}') else {
                break;
            };
            let inside = &rest[start + 1..start + length];
            out.push_str(&rest[..start]);
            // 修飾キーで始まるものだけがキー({date+3b} は書式)
            let is_key = ["Ctrl", "Shift", "Opt"]
                .iter()
                .any(|modifier| inside.split('+').next() == Some(modifier));
            if is_key {
                let names: Vec<&str> = inside
                    .split('+')
                    .map(|key| self.key_label(key, values::SWITCH_SEPARATE))
                    .collect();
                out.push_str(&names.join("+"));
            } else {
                out.push_str(&rest[start..=start + length]);
            }
            rest = &rest[start + length + 1..];
        }
        out + rest
    }

    /// page の，この OS の補足の文(linux が無ければ win)
    pub fn notes(&self, page: &Page) -> Vec<String> {
        let own = if cfg!(target_os = "linux") {
            page.os.get("linux").or(page.os.get("win"))
        } else {
            page.os.get("win")
        };
        page.os
            .get("all")
            .into_iter()
            .chain(own)
            .map(|text| self.plain(text))
            .collect()
    }

    /// キーキャップに出すキーの名前(Windows と Linux)．switch は入力モードの切り替え方(values の SWITCH_…)
    pub fn key_label<'a>(&'a self, key: &'a str, switch: &str) -> &'a str {
        let find = |table: &str| self.keys.get(table).and_then(|names| names.get(key));
        let table = match switch {
            values::SWITCH_SINGLE => "winSingle",
            values::SWITCH_ALT => "winAlt",
            values::SWITCH_CTRL_SPACE => "winCtrlSpace",
            _ => "win",
        };
        find(table)
            .or_else(|| find("win"))
            .or_else(|| find("common"))
            .map_or(key, String::as_str)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::catalog::Catalog;
    use crate::pages::{self, Control, Row};

    /// 設定の画面で，その項目を変える行
    fn row(path: &str) -> Option<Row> {
        pages::BUILT
            .iter()
            .filter_map(|page| pages::sections(*page))
            .flatten()
            .flat_map(|section| section.rows)
            .find(|row| row.path == path && row.has_value())
    }

    #[test]
    fn 働かない機能のページは出さない() {
        for (os, shown) in [("win", true), ("linux", false), ("mac", false)] {
            let mut guide = Guide::load().unwrap();
            guide.limit(os);
            assert_eq!(guide.page_index("games").is_some(), shown, "{os}");
            let see = guide.pages.iter().flat_map(|page| &page.see);
            assert!(see.into_iter().all(|id| guide.page_index(id).is_some()));
        }
    }

    #[test]
    fn 切り替えキーの選択肢は出すものだけを順に並べる() {
        let mut guide = Guide::load().unwrap();
        let values = |guide: &Guide| -> Vec<String> {
            let options = &guide.settings[values::SWITCH].options;
            options.iter().map(|option| option.value.clone()).collect()
        };
        assert_eq!(values(&guide), ["separate", "single"]);
        guide.offer(values::SWITCH, &["alt", "ctrlSpace", "single"]);
        assert_eq!(values(&guide), ["alt", "ctrlSpace", "single"]);
    }

    #[test]
    fn 埋め込んだデータを読める() {
        let guide = Guide::load().unwrap();
        assert_eq!(guide.chapters.len(), 11);
        assert_eq!(guide.pages.len(), 76);
        assert_eq!(guide.chapter_pages(0), 0..9);
        assert_eq!(guide.contents(), Some(8));
        assert_eq!(guide.chapter_of(9), 1);
        assert_eq!(guide.key_label("toJa", values::SWITCH_SEPARATE), "変換");
        assert_eq!(guide.key_label("toJa", values::SWITCH_SINGLE), "半角/全角");
        assert_eq!(guide.key_label("toJa", values::SWITCH_ALT), "右 Alt");
        assert_eq!(
            guide.key_label("toEn", values::SWITCH_CTRL_SPACE),
            "Ctrl + Space"
        );
        assert_eq!(guide.key_label("Down", values::SWITCH_SEPARATE), "↓");
        assert_eq!(guide.key_label("Enter", values::SWITCH_SEPARATE), "Enter");
    }

    #[test]
    fn 値と範囲は設定の画面と同じ() {
        let guide = Guide::load().unwrap();
        let catalog = Catalog::load().unwrap();
        for (path, setting) in &guide.settings {
            // テーマは設定の画面では 1 つずつ行にしている
            if path.starts_with('@') || path == "theme" {
                continue;
            }
            // ほかの OS だけで働く設定は，この OS の設定の画面に無い
            let os = if cfg!(windows) { "win" } else { "linux" };
            let elsewhere = guide.pages.iter().any(|page| {
                page.set.iter().chain(&page.more).any(|name| name == path)
                    && !page.only.is_empty()
                    && page.only.iter().all(|only| only != os)
            });
            if elsewhere {
                continue;
            }
            let row = row(path);
            match setting.kind {
                SettingKind::Toggle => {
                    let row = row.unwrap_or_else(|| panic!("{path} の行がない"));
                    assert_eq!(row.control, Control::Toggle, "{path}");
                }
                SettingKind::Pick => {
                    let Some(Control::Choice(options)) = row.map(|row| row.control) else {
                        panic!("{path} の選択肢がない");
                    };
                    let values: Vec<&str> = setting
                        .options
                        .iter()
                        .map(|option| option.value.as_str())
                        .collect();
                    let expected: Vec<&str> = options.iter().map(|(value, _)| *value).collect();
                    assert_eq!(values, expected, "{path}");
                }
                SettingKind::Num => {
                    let (range, step) = match row.map(|row| row.control) {
                        Some(Control::Stepper(kind) | Control::Slider(kind)) => {
                            (kind.range(&catalog), kind.step(&catalog))
                        }
                        Some(Control::Seconds(kind)) => {
                            (kind.range(&catalog), kind.seconds_step(&catalog))
                        }
                        other => panic!("{path}: {other:?}"),
                    };
                    assert_eq!(
                        (setting.min, setting.max, setting.step),
                        (range.lower(), range.upper(), step),
                        "{path}"
                    );
                }
                SettingKind::List | SettingKind::Note => {}
            }
        }
    }

    /// 打つキー(ローマ字)と結果を，設定の画面で項目の横に出す見本(本物のエンジンのテストで確かめたもの)とそろえる
    #[test]
    fn 誤って記憶した語句の見本は設定の画面の見本と同じ() {
        use crate::strings::extras;
        let guide = Guide::load().unwrap();
        let page = &guide.pages[guide.page_index("loose").unwrap()];
        for (setting, variable, (reading, candidate)) in [
            ("looseReadings", "bm", extras::LOOSE_READINGS_EXAMPLE),
            ("phoneticSpelling", "cm", extras::PHONETIC_SPELLING_EXAMPLE),
        ] {
            let Some(Variable::Map { of, map }) = page.vars.get(variable) else {
                panic!("{variable}");
            };
            assert_eq!(of, setting);
            assert_eq!(map["true"], format!("*{candidate}"));
            let typed = page.scenes[0]
                .steps
                .iter()
                .filter_map(|step| step.get("type")?.as_str())
                .any(|keys| player::readings(keys).last().map(String::as_str) == Some(reading));
            assert!(typed, "{reading}");
        }
    }

    #[test]
    fn 設定の画面のページの表は_今あるページを指す() {
        let guide = Guide::load().unwrap();
        for name in guide.places.keys() {
            let page = pages::Page::ALL
                .iter()
                .find(|page| format!("{page:?}").eq_ignore_ascii_case(name))
                .unwrap_or_else(|| panic!("{name}"));
            assert_eq!(page.title(), guide.places[name], "{name}");
        }
        assert!(!serde_json::to_string(&guide.pages[74].body)
            .unwrap()
            .contains("{{"));
    }

    #[test]
    fn 文の中のキーを画面の名前にし_書式はそのまま残す() {
        let guide = Guide::load().unwrap();
        assert_eq!(guide.plain("{Ctrl+Opt+E} で起動"), "Ctrl+Alt+E で起動");
        assert_eq!(guide.plain("{Shift+Left} と {Opt}"), "Shift+← と Alt");
        assert_eq!(guide.plain("{date} などの書式"), "{date} などの書式");
        assert_eq!(guide.plain("{date+3b} まで"), "{date+3b} まで");
    }

    #[test]
    fn 数の値を単位を付けて出す() {
        let guide = Guide::load().unwrap();
        let text = |name: &str, value| guide.settings[name].number_text(value);
        assert_eq!(text("liveConversionDelay", 0.4), "0.4 秒");
        assert_eq!(text("liveConversionSkipLength", 0.0), "オフ");
        assert_eq!(text("liveConversionSkipLength", 2.0), "2 文字以下");
        assert_eq!(text("paletteScale", 0.8), "80 %");
        assert_eq!(guide.settings["liveConversionDelay"].snapped(0.34), 0.3);
        assert_eq!(guide.settings["paletteCellSize"].snapped(99.0), 64.0);
    }

    #[test]
    fn 項目の名前は設定の画面と同じ() {
        let guide = Guide::load().unwrap();
        let mut different = Vec::new();
        for (path, setting) in &guide.settings {
            if let Some(row) = row(path) {
                if row.title != setting.label {
                    different.push(format!("{path}: {} / {}", setting.label, row.title));
                }
                if let Control::Choice(options) = row.control {
                    for (option, (_, label)) in setting.options.iter().zip(options) {
                        if option.label.text() != *label {
                            different.push(format!("{path}: {} / {label}", option.label.text()));
                        }
                    }
                }
            }
        }
        assert!(different.is_empty(), "{}", different.join("\n"));
    }
}
