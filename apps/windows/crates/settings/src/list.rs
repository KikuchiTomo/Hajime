#![forbid(unsafe_code)]

//! 決まりの一覧(補正の置き換え・直さない語句・ローマ字・いつも英語/日本語にする語・見分け方の決まり)の編集．
//! 一覧は設定のファイルの JSON の配列のまま扱い，足す・消すは新しい配列を作ってエンジンに書いてもらう．
//! 形の確かめはエンジンが設定のファイルを読むときと同じに行うので，書いたあとに残っていなければ形が誤っている

use crate::options::{Choice, ChoiceGroup};
use serde_json::{Map, Value};

/// 一覧の 1 つの欄
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Field {
    /// オブジェクトの名前．None なら一覧は文字列の配列(欄は 1 つだけ)
    pub name: Option<&'static str>,
    pub label: &'static str,
    /// 選ぶ欄の選択肢．None なら打つ欄
    pub choices: Option<&'static [Choice]>,
    /// 選ぶ欄の一覧の組(見出しと区切りの線)．空なら組に分けない
    pub groups: &'static [ChoiceGroup],
    /// 行を見分ける欄か(同じ値の行は置き換える)
    pub key: bool,
    /// キーの書き方の欄(keys::canonical で整え，読めなければ足さない)
    pub notation: bool,
    /// 空のままでも足せる欄(ユーザー辞書のコメント)
    pub optional: bool,
    /// 入力欄の案内(None なら label)．表の見出しは label のまま
    pub prompt: Option<&'static str>,
    /// 選ぶ欄の初めの選択肢の番号(判別ルールの「前: 日本語 → 日本語」．macOS の WordLanguagePage)
    pub default_choice: usize,
}

impl Field {
    /// 文字列の配列の欄
    pub const fn text(label: &'static str) -> Self {
        Self {
            name: None,
            label,
            choices: None,
            key: true,
            notation: false,
            optional: false,
            prompt: None,
            default_choice: 0,
            groups: &[],
        }
    }

    pub const fn named(name: &'static str, label: &'static str, key: bool) -> Self {
        Self {
            name: Some(name),
            label,
            choices: None,
            key,
            notation: false,
            optional: false,
            prompt: None,
            default_choice: 0,
            groups: &[],
        }
    }

    pub const fn choice(
        name: &'static str,
        label: &'static str,
        choices: &'static [Choice],
        key: bool,
    ) -> Self {
        Self {
            name: Some(name),
            label,
            choices: Some(choices),
            key,
            notation: false,
            optional: false,
            prompt: None,
            default_choice: 0,
            groups: &[],
        }
    }

    /// キーの書き方の欄
    pub const fn key_notation(name: &'static str, label: &'static str, key: bool) -> Self {
        Self {
            name: Some(name),
            label,
            choices: None,
            key,
            notation: true,
            optional: false,
            prompt: None,
            default_choice: 0,
            groups: &[],
        }
    }

    /// 空のままでも足せる欄にする
    pub const fn optional(self) -> Self {
        Self {
            optional: true,
            ..self
        }
    }

    /// 選ぶ欄の初めの選択肢を決める
    pub const fn default_choice(self, index: usize) -> Self {
        Self {
            default_choice: index,
            ..self
        }
    }

    /// 選ぶ欄の一覧を組に分ける(品詞)
    pub const fn grouped(self, groups: &'static [ChoiceGroup]) -> Self {
        Self { groups, ..self }
    }

    /// 入力欄の案内を label と別にする(「コメント(省略可)」)
    pub const fn prompt(self, prompt: &'static str) -> Self {
        Self {
            prompt: Some(prompt),
            ..self
        }
    }

    /// 画面に出す文字(選ぶ欄は選択肢の名前，キーは Windows の名前)
    pub fn display(&self, value: &str) -> String {
        if self.notation {
            return crate::keys::display(value);
        }
        self.choices
            .and_then(|choices| choices.iter().find(|(raw, _)| *raw == value))
            .map_or_else(|| value.to_string(), |(_, label)| (*label).to_string())
    }
}

/// 一覧の形
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ListSpec {
    /// 値の道筋(「correction.rules」)
    pub path: &'static str,
    pub fields: &'static [Field],
    /// 一覧が空のときの文
    pub empty: &'static str,
    /// 形が誤っていて残らなかったときの文
    pub invalid: crate::strings::Text,
    /// 打つ欄を足す前に小文字にするか(英語と日本語の語)
    pub lowercase: bool,
    /// 足した語と同じ語を，この一覧からは除く(いつも英語にする語といつも日本語にする語)
    pub exclusive_with: Option<&'static str>,
}

/// 一覧の 1 行(欄ごとの値．選ぶ欄は設定のファイルに書く値)
pub type Item = Vec<String>;

/// 行ごとの有効・無効の値の名前(コマンドと変換マクロ)
const ENABLED: &str = "isEnabled";
/// 行を見分ける値の名前(コマンドと変換マクロ．エンジンが振る)
const ID: &str = "id";

/// 除外設定の一覧の道筋と，アプリの欄の名前
const PROFILE_RULES: &str = "profileRules";
const APPLICATION: &str = "applicationPrefix";
/// Windows のアプリ(実行ファイル)の名前の終わり
const EXECUTABLE_SUFFIX: &str = ".exe";
/// 既定で入れてある Linux のアプリ(小文字．core の DefaultSettings.linuxApplications と同じ)．Windows では出さない
const LINUX_APPLICATIONS: &[&str] = &[
    "gnome-terminal-server",
    "org.gnome.terminal",
    "org.gnome.ptyxis",
    "org.gnome.console",
    "org.kde.konsole",
    "konsole",
    "kitty",
    "alacritty",
    "foot",
    "xterm",
    "terminator",
    "tilix",
    "xfce4-terminal",
    "lxterminal",
    "mate-terminal",
    "qterminal",
    "org.wezfurlong.wezterm",
    "org.kde.yakuake",
    "yakuake",
    "guake",
    "urxvt",
    "st-256color",
    "code",
    "org.gnome.builder",
    "org.kde.kate",
    "geany",
    "gvim",
    "emacs",
];
/// 既定で入れてあるアプリのうち，macOS でだけ使う名前(小文字)．Linux では出さない
/// (Linux のアプリの名前も点を含むので，点の有無では分けられない)
const MAC_APPLICATIONS: &[&str] = &[
    "com.apple.terminal",
    "com.googlecode.iterm2",
    "net.kovidgoyal.kitty",
    "io.alacritty",
    "org.alacritty",
    "com.github.wez.wezterm",
    "com.todesktop.230313mzl4w4u92",
    "com.jetbrains.",
    "com.google.android.studio",
    "com.apple.dt.xcode",
    "com.sublimetext.",
    "org.vim.macvim",
    "com.panic.nova",
];

/// 除外設定のアプリの名前が，ほかの OS のものか．実行ファイルの名前(.exe で終わる)は Windows，
/// 点を含むほかの名前は，Windows では macOS(固有 ID)のものとみなす
fn belongs_to_other_os(name: &str, on_linux: bool) -> bool {
    let name = name.to_lowercase();
    if LINUX_APPLICATIONS.contains(&name.as_str()) {
        return !on_linux;
    }
    if name.ends_with(EXECUTABLE_SUFFIX) {
        return on_linux;
    }
    if on_linux {
        MAC_APPLICATIONS.contains(&name.as_str())
    } else {
        name.contains('.')
    }
}

impl ListSpec {
    fn is_strings(&self) -> bool {
        self.fields
            .first()
            .is_some_and(|field| field.name.is_none())
    }

    /// 配列を行にする．形の合わない要素は飛ばす
    pub fn items(&self, list: Option<&Value>) -> Vec<Item> {
        let Some(Value::Array(elements)) = list else {
            return Vec::new();
        };
        elements
            .iter()
            .filter_map(|element| self.item(element))
            .collect()
    }

    fn item(&self, element: &Value) -> Option<Item> {
        if self.is_other_os_application(element) {
            return None;
        }
        if self.is_strings() {
            return element.as_str().map(|text| vec![text.to_string()]);
        }
        self.fields
            .iter()
            .map(|field| {
                let value = field.name.and_then(|name| element.get(name));
                match value {
                    // 空でもよい欄は，空のとき設定のファイルに書かれない(ローマ字の「次の入力」)
                    None if field.optional => Some(String::new()),
                    value => value.and_then(Value::as_str).map(str::to_string),
                }
            })
            .collect()
    }

    /// 除外設定の，ほかの OS のアプリの行か．設定の既定値は 3 つの OS で同じなので入っているが，この OS では使わない．
    /// 表には出さず，要素は消さずに残す
    /// (行の番号は表に出す行で数えるので，足す・消す・書き換えるときも元の要素のまま残る)
    fn is_other_os_application(&self, element: &Value) -> bool {
        // テストは，どの OS で動かしても Windows の分け方で確かめる(Linux の分け方は belongs_to_other_os を直接確かめる)
        let on_linux = cfg!(all(target_os = "linux", not(test)));
        self.path == PROFILE_RULES
            && element
                .get(APPLICATION)
                .and_then(Value::as_str)
                .is_some_and(|name| belongs_to_other_os(name, on_linux))
    }

    /// 足しても表に出ない行か(ほかの OS のアプリの除外設定)
    pub fn is_hidden(&self, item: &Item) -> bool {
        self.is_other_os_application(&self.element(item))
    }

    /// 入力欄の値から行を作る．打つ欄は前後の空白を除く
    pub fn make(&self, values: &[String]) -> Item {
        self.fields
            .iter()
            .zip(values)
            .map(|(field, value)| {
                let value = value.trim();
                if field.notation {
                    crate::keys::canonical(value).unwrap_or_else(|| value.to_string())
                } else if field.choices.is_none() && self.lowercase {
                    value.to_lowercase()
                } else {
                    value.to_string()
                }
            })
            .collect()
    }

    fn element(&self, item: &Item) -> Value {
        if self.is_strings() {
            return Value::String(item.first().cloned().unwrap_or_default());
        }
        let mut object = Map::new();
        for (field, value) in self.fields.iter().zip(item) {
            if let Some(name) = field.name {
                object.insert(name.to_string(), Value::String(value.clone()));
            }
        }
        Value::Object(object)
    }

    /// 行を見分ける欄が同じか．見分ける欄の無い一覧(キー設定の表)は同じ行を何度でも足せる
    pub fn same_key(&self, a: &Item, b: &Item) -> bool {
        self.fields.iter().any(|field| field.key)
            && self
                .fields
                .iter()
                .enumerate()
                .filter(|(_, field)| field.key)
                .all(|(index, _)| a.get(index) == b.get(index))
    }

    /// 形の合う要素と，その行．一覧の要素の並びのまま
    fn entries(&self, list: Option<&Value>) -> Vec<(Value, Option<Item>)> {
        let Some(Value::Array(elements)) = list else {
            return Vec::new();
        };
        elements
            .iter()
            .map(|element| (element.clone(), self.item(element)))
            .collect()
    }

    /// 行を足した配列．見分ける欄が同じ行があれば置き換える．置き換えるときは，欄に無い値(コマンドやマクロの
    /// id・isEnabled など)を元の要素から引き継ぐ(落とすとエンジンが新しい id を振り，オフにしたものがオンに戻る)
    pub fn upsert(&self, list: Option<&Value>, item: &Item) -> Value {
        let mut entries = self.entries(list);
        let existing = entries.iter().position(|(_, existing)| {
            existing
                .as_ref()
                .is_some_and(|existing| self.same_key(existing, item))
        });
        match existing {
            Some(index) => {
                let merged = self.merged(&entries[index].0, item);
                entries[index] = (merged, Some(item.clone()));
            }
            None => entries.push((self.element(item), Some(item.clone()))),
        }
        Value::Array(entries.into_iter().map(|(element, _)| element).collect())
    }

    /// 元の要素の欄の値を item で置き換えた要素
    fn merged(&self, original: &Value, item: &Item) -> Value {
        match (original, self.element(item)) {
            (Value::Object(original), Value::Object(values)) => {
                let mut object = original.clone();
                object.extend(values);
                Value::Object(object)
            }
            (_, element) => element,
        }
    }

    /// index 番目の行(items の並び)の元の要素
    pub fn element_at(&self, list: Option<&Value>, index: usize) -> Option<Value> {
        self.entries(list)
            .into_iter()
            .filter(|(_, item)| item.is_some())
            .nth(index)
            .map(|(element, _)| element)
    }

    /// upsert と同じ．新しく足すときは，欄に無い値を base(書き換える前の行の要素)から引き継ぐ
    pub fn upsert_with(&self, list: Option<&Value>, item: &Item, base: Option<&Value>) -> Value {
        let mut result = self.upsert(list, item);
        let added = !self
            .items(list)
            .iter()
            .any(|existing| self.same_key(existing, item));
        if let (true, Some(base), Value::Array(elements)) = (added, base, &mut result) {
            if let Some(last) = elements.last_mut() {
                *last = self.merged(base, item);
            }
        }
        result
    }

    /// index 番目の行(items の並び)を，同じ位置のまま item に書き換えた配列．欄に無い値は元の要素から引き継ぐ．
    /// ほかの行と見分ける欄が同じになるなら None(そのときは upsert でその行に重ねる)．
    /// キー設定の表のように並びに意味がある一覧で，書き換えた行が末尾へ動いて効き方が変わらないようにする
    pub fn replace_at(&self, list: Option<&Value>, index: usize, item: &Item) -> Option<Value> {
        let collides = self
            .items(list)
            .iter()
            .enumerate()
            .any(|(position, existing)| position != index && self.same_key(existing, item));
        if collides {
            return None;
        }
        let mut position = 0;
        let mut replaced = false;
        let elements = self
            .entries(list)
            .into_iter()
            .map(|(element, row)| {
                if row.is_none() {
                    return element;
                }
                position += 1;
                if position - 1 == index {
                    replaced = true;
                    self.merged(&element, item)
                } else {
                    element
                }
            })
            .collect();
        replaced.then_some(Value::Array(elements))
    }

    /// index 番目の行(items の並び)の id(コマンドと変換マクロ．無ければ None)
    pub fn id_at(&self, list: Option<&Value>, index: usize) -> Option<String> {
        self.element_at(list, index)?
            .get(ID)
            .and_then(Value::as_str)
            .map(str::to_string)
    }

    /// id の要素を，同じ位置のまま item に書き換えた配列．欄に無い値(id・isEnabled)は元の要素から引き継ぐ．
    /// id の要素が無ければ None．同じ読みのコマンドがいくつあっても，書き換えるのは id の 1 つだけ(macOS の CommandsPage)
    pub fn replace_id(&self, list: Option<&Value>, id: &str, item: &Item) -> Option<Value> {
        let mut replaced = false;
        let elements = self
            .entries(list)
            .into_iter()
            .map(|(element, row)| {
                if !replaced && row.is_some() && element.get(ID).and_then(Value::as_str) == Some(id)
                {
                    replaced = true;
                    self.merged(&element, item)
                } else {
                    element
                }
            })
            .collect();
        replaced.then_some(Value::Array(elements))
    }

    /// index 番目の行(items の並び)の field 番目の欄を value にした配列．ほかの値と行の位置は元のまま．
    /// 表の中の選ぶ欄で選び直したときにすぐ書く(macOS の ExclusionsPage の動作の Picker)．行や欄が無ければ None
    pub fn set_field_at(
        &self,
        list: Option<&Value>,
        index: usize,
        field: usize,
        value: &str,
    ) -> Option<Value> {
        let name = self.fields.get(field)?.name?;
        let mut position = 0;
        let mut changed = false;
        let elements = self
            .entries(list)
            .into_iter()
            .map(|(mut element, row)| {
                if row.is_none() {
                    return element;
                }
                position += 1;
                if position - 1 == index {
                    if let Value::Object(object) = &mut element {
                        object.insert(name.to_string(), Value::String(value.to_string()));
                        changed = true;
                    }
                }
                element
            })
            .collect();
        changed.then_some(Value::Array(elements))
    }

    /// index 番目の行(items の並び)を offset だけ上(負)か下(正)の行と入れ替えた配列．
    /// 表に出さない要素(除外設定の macOS のアプリ)は元の位置のまま残す．動かせなければ None
    pub fn move_by(&self, list: Option<&Value>, index: usize, offset: isize) -> Option<Value> {
        let mut elements = match list {
            Some(Value::Array(elements)) => elements.clone(),
            _ => return None,
        };
        // 表に出す行の，配列の中の位置
        let shown: Vec<usize> = elements
            .iter()
            .enumerate()
            .filter(|(_, element)| self.item(element).is_some())
            .map(|(position, _)| position)
            .collect();
        let target = index.checked_add_signed(offset)?;
        let (from, to) = (*shown.get(index)?, *shown.get(target)?);
        elements.swap(from, to);
        Some(Value::Array(elements))
    }

    /// 文字列の配列から text を除いた配列(exclusive_with の一覧に使う)
    pub fn without(list: Option<&Value>, text: &str) -> Value {
        let elements = match list {
            Some(Value::Array(elements)) => elements.clone(),
            _ => Vec::new(),
        };
        Value::Array(
            elements
                .into_iter()
                .filter(|element| element.as_str() != Some(text))
                .collect(),
        )
    }

    /// indices の行(items の並び)を除いた配列．残す要素は元のまま(欄に無い値も落とさない)．
    /// 表に出さない要素(除外設定の macOS のアプリ)も残す
    pub fn remove(&self, list: Option<&Value>, indices: &[usize]) -> Value {
        let mut position = 0;
        let elements = self
            .entries(list)
            .into_iter()
            .filter_map(|(element, item)| {
                if item.is_none() {
                    return self.is_other_os_application(&element).then_some(element);
                }
                position += 1;
                (!indices.contains(&(position - 1))).then_some(element)
            })
            .collect();
        Value::Array(elements)
    }

    /// indices の行(items の並び)を，それぞれ元の行のすぐ下に複製した配列．ほかの要素は元のまま．
    /// キー設定の表は上の行が優先なので，複製を元の行の隣に置いて，書き換える前の動きを変えない(macOS と同じ)
    pub fn duplicate(&self, list: Option<&Value>, indices: &[usize]) -> Value {
        let mut position = 0;
        let mut elements = Vec::new();
        for (element, item) in self.entries(list) {
            let copies = item.is_some() && {
                position += 1;
                indices.contains(&(position - 1))
            };
            if copies {
                elements.push(element.clone());
            }
            elements.push(element);
        }
        Value::Array(elements)
    }

    pub fn contains(&self, list: Option<&Value>, item: &Item) -> bool {
        self.items(list).contains(item)
    }

    /// 画面の側で確かめられる形(キーの書き方)が合っているか．空でもよいキーの欄は空でよい．
    /// 変換マクロのショートカットは，文字を打てなくなる(修飾キーの無い文字の)キーにはできない
    pub fn is_valid(&self, item: &Item) -> bool {
        self.fields.iter().zip(item).all(|(field, value)| {
            if !field.notation || (field.optional && value.trim().is_empty()) {
                return true;
            }
            crate::keys::canonical(value)
                .is_some_and(|key| self.path != "macros" || !crate::keys::is_plain_character(&key))
        })
    }

    /// 変換マクロのショートカットに，文字を打てなくなるキーを書いたか(足す前に知らせる)
    pub fn has_plain_character_shortcut(&self, item: &Item) -> bool {
        self.path == "macros"
            && self.fields.iter().zip(item).any(|(field, value)| {
                field.notation
                    && crate::keys::canonical(value)
                        .is_some_and(|key| crate::keys::is_plain_character(&key))
            })
    }

    /// 打つ欄が埋まっているか(足すボタンを使えるか)
    pub fn is_filled(&self, values: &[String]) -> bool {
        self.fields.iter().zip(values).all(|(field, value)| {
            field.choices.is_some() || field.optional || !value.trim().is_empty()
        })
    }

    /// 表に出す文字
    /// 行ごとに有効・無効を切り替えられる一覧か(コマンドと変換マクロ．macOS は行ごとのオン・オフ)
    pub fn has_enabled_flag(&self) -> bool {
        matches!(self.path, "commands" | "macros")
    }

    /// 行ごとの有効・無効(items の並び．値が無ければ有効)
    pub fn enabled_flags(&self, list: Option<&Value>) -> Vec<bool> {
        self.entries(list)
            .into_iter()
            .filter(|(_, item)| item.is_some())
            .map(|(element, _)| {
                element
                    .get(ENABLED)
                    .and_then(Value::as_bool)
                    .unwrap_or(true)
            })
            .collect()
    }

    /// indices の行(items の並び)の有効・無効を切り替えた配列．ほかの値は元のまま
    pub fn toggle_enabled(&self, list: Option<&Value>, indices: &[usize]) -> Value {
        let mut position = 0;
        let elements = self
            .entries(list)
            .into_iter()
            .map(|(mut element, item)| {
                if item.is_none() {
                    return element;
                }
                position += 1;
                if indices.contains(&(position - 1)) {
                    if let Value::Object(object) = &mut element {
                        let enabled = object.get(ENABLED).and_then(Value::as_bool).unwrap_or(true);
                        object.insert(ENABLED.to_string(), Value::Bool(!enabled));
                    }
                }
                element
            })
            .collect();
        Value::Array(elements)
    }

    pub fn display(&self, item: &Item) -> Vec<String> {
        self.fields
            .iter()
            .zip(item)
            .map(|(field, value)| field.display(value))
            .collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn 空でもよい欄は設定のファイルに無くても行にし_書き換えても落とさない() {
        const FIELDS: &[Field] = &[
            Field::named("keys", "入力", true),
            Field::named("kana", "出力", false).optional(),
            Field::named("next", "次の入力", false).optional(),
        ];
        let spec = ListSpec {
            path: "customRomaji",
            fields: FIELDS,
            empty: "",
            invalid: crate::strings::Text::Fixed(""),
            lowercase: false,
            exclusive_with: None,
        };
        let list = serde_json::json!([
            {"keys": "wyi", "kana": "ゐ"},
            {"keys": "tt", "kana": "っ", "next": "t"},
        ]);
        let items = spec.items(Some(&list));
        assert_eq!(items[0], vec!["wyi", "ゐ", ""]);
        assert_eq!(items[1], vec!["tt", "っ", "t"]);
        // 出力だけを書き換えても「次の入力」は残る
        let edited = spec
            .replace_at(Some(&list), 1, &vec!["tt".into(), "ッ".into(), "t".into()])
            .unwrap();
        assert_eq!(
            edited[1],
            serde_json::json!({"keys": "tt", "kana": "ッ", "next": "t"})
        );
        // 名前の無い欄(必ず要る欄)が欠けた要素は行にしない
        assert!(spec
            .items(Some(&serde_json::json!([{"kana": "ゐ"}])))
            .is_empty());
    }
    use serde_json::json;

    const RULE_FIELDS: &[Field] = &[
        Field::named("typed", "打った英字", true),
        Field::named("word", "置き換える語句", false),
    ];
    const RULES: ListSpec = ListSpec {
        path: "correction.rules",
        fields: RULE_FIELDS,
        empty: "",
        invalid: crate::strings::Text::Fixed(""),
        lowercase: false,
        exclusive_with: None,
    };

    const WORD_FIELDS: &[Field] = &[Field::text("英字で打つ語")];
    const WORDS: ListSpec = ListSpec {
        path: "wordLanguage.englishWords",
        fields: WORD_FIELDS,
        empty: "",
        invalid: crate::strings::Text::Fixed(""),
        lowercase: true,
        exclusive_with: Some("wordLanguage.japaneseWords"),
    };

    const LANGUAGES: &[Choice] = &[("english", "英語"), ("japanese", "日本語")];
    const CONTEXTS: &[Choice] = &[("afterEnglish", "英語"), ("afterJapanese", "日本語")];
    const LANGUAGE_FIELDS: &[Field] = &[
        Field::named("word", "語", true),
        Field::choice("context", "前", CONTEXTS, true),
        Field::choice("language", "結果", LANGUAGES, false),
    ];
    const LANGUAGE_RULES: ListSpec = ListSpec {
        path: "wordLanguage.rules",
        fields: LANGUAGE_FIELDS,
        empty: "",
        invalid: crate::strings::Text::Fixed(""),
        lowercase: true,
        exclusive_with: None,
    };

    const APP_FIELDS: &[Field] = &[
        Field::named("applicationPrefix", "アプリ", true),
        Field::named("profile", "動作", true),
    ];
    const APPS: ListSpec = ListSpec {
        path: "profileRules",
        fields: APP_FIELDS,
        empty: "",
        invalid: crate::strings::Text::Fixed(""),
        lowercase: true,
        exclusive_with: None,
    };

    fn texts(values: &[&str]) -> Vec<String> {
        values.iter().map(|value| value.to_string()).collect()
    }

    #[test]
    fn オブジェクトの配列を行にする() {
        let list = json!([{"typed": "teh", "word": "the"}, 3]);
        assert_eq!(RULES.items(Some(&list)), vec![texts(&["teh", "the"])]);
    }

    #[test]
    fn 見分ける欄が同じ行は置き換える() {
        let list = json!([{"typed": "teh", "word": "the"}]);
        let item = RULES.make(&texts(&[" teh ", "THE"]));
        assert_eq!(
            RULES.upsert(Some(&list), &item),
            json!([{"typed": "teh", "word": "THE"}])
        );
        let other = RULES.make(&texts(&["adn", "and"]));
        assert_eq!(
            RULES.upsert(Some(&list), &other).as_array().unwrap().len(),
            2
        );
    }

    #[test]
    fn 選ぶ欄も見分けに使う() {
        let list = json!([{"word": "make", "context": "afterEnglish", "language": "english"}]);
        let japanese = LANGUAGE_RULES.make(&texts(&["Make", "afterJapanese", "japanese"]));
        assert_eq!(
            LANGUAGE_RULES
                .upsert(Some(&list), &japanese)
                .as_array()
                .unwrap()
                .len(),
            2
        );
        let changed = LANGUAGE_RULES.make(&texts(&["make", "afterEnglish", "japanese"]));
        assert_eq!(
            LANGUAGE_RULES.upsert(Some(&list), &changed),
            json!([{"word": "make", "context": "afterEnglish", "language": "japanese"}])
        );
        assert_eq!(
            LANGUAGE_RULES.display(&changed),
            texts(&["make", "英語", "日本語"])
        );
    }

    #[test]
    fn 文字列の配列は小文字にして足す() {
        let item = WORDS.make(&texts(&["Swift"]));
        assert_eq!(WORDS.upsert(None, &item), json!(["swift"]));
        assert!(WORDS.contains(Some(&json!(["swift"])), &item));
        assert_eq!(
            ListSpec::without(Some(&json!(["swift", "rust"])), "swift"),
            json!(["rust"])
        );
    }

    const KEYMAP_FIELDS: &[Field] = &[
        Field::choice("state", "状態", CONTEXTS, false),
        Field::key_notation("key", "キー", false),
        Field::choice("command", "コマンド", LANGUAGES, false),
    ];
    const KEYMAP: ListSpec = ListSpec {
        path: "keymap",
        fields: KEYMAP_FIELDS,
        empty: "",
        invalid: crate::strings::Text::Fixed(""),
        lowercase: false,
        exclusive_with: None,
    };

    #[test]
    fn キー設定の表は同じ行も後ろに足す() {
        let list = json!([{"state": "afterEnglish", "key": "Enter", "command": "english"}]);
        let item = KEYMAP.make(&texts(&["afterEnglish", "enter", "english"]));
        assert_eq!(item[1], "Enter");
        assert_eq!(
            KEYMAP.upsert(Some(&list), &item).as_array().unwrap().len(),
            2
        );
        assert!(KEYMAP.is_valid(&item));
        assert!(!KEYMAP.is_valid(&KEYMAP.make(&texts(&["afterEnglish", "Hyper k", "english"]))));
        assert_eq!(
            KEYMAP.display(&KEYMAP.make(&texts(&["afterEnglish", "alt k", "english"])))[1],
            "Alt+K"
        );
    }

    #[test]
    fn 選んだ行を消す() {
        let list = json!(["a", "b", "c"]);
        assert_eq!(WORDS.remove(Some(&list), &[0, 2]), json!(["b"]));
        // 複製は，選んだ行のすぐ下に入る
        assert_eq!(
            WORDS.duplicate(Some(&list), &[0, 2]),
            json!(["a", "a", "b", "c", "c"])
        );
        assert_eq!(WORDS.duplicate(Some(&list), &[]), list);
    }

    #[test]
    fn 打つ欄をすべて埋める() {
        assert!(!RULES.is_filled(&texts(&["teh", " "])));
        assert!(RULES.is_filled(&texts(&["teh", "the"])));
        assert!(LANGUAGE_RULES.is_filled(&texts(&["make", "", ""])));
    }

    #[test]
    fn 行ごとに有効と無効を切り替える() {
        const MACROS: ListSpec = ListSpec {
            path: "macros",
            fields: RULE_FIELDS,
            ..RULES
        };
        let list = json!([
            {"id": "a", "typed": "a", "word": "A"},
            {"id": "b", "isEnabled": false, "typed": "b", "word": "B"},
        ]);
        assert!(MACROS.has_enabled_flag());
        assert!(!RULES.has_enabled_flag());
        assert_eq!(MACROS.enabled_flags(Some(&list)), vec![true, false]);
        let toggled = MACROS.toggle_enabled(Some(&list), &[0, 1]);
        assert_eq!(MACROS.enabled_flags(Some(&toggled)), vec![false, true]);
        assert_eq!(toggled[0]["id"], "a");
    }

    #[test]
    fn 足す_消す_書き換えるときに欄に無い値を落とさない() {
        let list = json!([
            {"id": "a", "isEnabled": false, "typed": "teh", "word": "the"},
            {"id": "b", "isEnabled": true, "typed": "adn", "word": "and"},
        ]);
        // 同じ見分ける欄の行を足すと，id と isEnabled を残して置き換える
        let item = vec!["teh".to_string(), "THE".to_string()];
        let upserted = RULES.upsert(Some(&list), &item);
        assert_eq!(
            upserted[0],
            json!({"id": "a", "isEnabled": false, "typed": "teh", "word": "THE"})
        );
        // 消しても残す行は元のまま
        let removed = RULES.remove(Some(&list), &[0]);
        assert_eq!(removed, json!([list[1].clone()]));
        // 選んだ行を書き換えると(消してから足す)，元の行の値を引き継ぐ
        let base = RULES.element_at(Some(&list), 0);
        let rest = RULES.remove(Some(&list), &[0]);
        let item = vec!["hte".to_string(), "the".to_string()];
        let edited = RULES.upsert_with(Some(&rest), &item, base.as_ref());
        assert_eq!(
            edited[1],
            json!({"id": "a", "isEnabled": false, "typed": "hte", "word": "the"})
        );
    }

    #[test]
    fn 除外設定の_macos_のアプリは出さずに残す() {
        let list = json!([
            {"applicationPrefix": "com.apple.Terminal", "profile": "terminal"},
            {"applicationPrefix": "cmd.exe", "profile": "terminal"},
            {"applicationPrefix": "com.jetbrains.", "profile": "programming"},
            {"applicationPrefix": "Code.EXE", "profile": "programming"},
            {"applicationPrefix": "notepad", "profile": "off"},
        ]);
        assert_eq!(
            APPS.items(Some(&list)),
            vec![
                texts(&["cmd.exe", "terminal"]),
                texts(&["Code.EXE", "programming"]),
                texts(&["notepad", "off"]),
            ]
        );
        // 表の 1 行目(cmd.exe)を消しても，macOS のアプリの行は残る
        assert_eq!(
            APPS.remove(Some(&list), &[0]),
            json!([
                list[0].clone(),
                list[2].clone(),
                list[3].clone(),
                list[4].clone()
            ])
        );
        // 表の行の番号は表に出す行で数える
        assert_eq!(APPS.element_at(Some(&list), 1), Some(list[3].clone()));
        // 足しても macOS のアプリの行は元のまま残る
        let added = APPS.upsert(Some(&list), &texts(&["wt.exe", "terminal"]));
        assert_eq!(added[0], list[0]);
        assert_eq!(
            added[5],
            json!({"applicationPrefix": "wt.exe", "profile": "terminal"})
        );
        // ほかの一覧は点を含む語も出す
        let words = json!(["node.js"]);
        assert_eq!(WORDS.items(Some(&words)), vec![texts(&["node.js"])]);
    }

    #[test]
    fn 表に出ない行は足す前に分かる() {
        // テストでは Windows の分け方で確かめる
        assert!(APPS.is_hidden(&texts(&["com.apple.terminal", "terminal"])));
        assert!(APPS.is_hidden(&texts(&["konsole", "terminal"])));
        assert!(!APPS.is_hidden(&texts(&["wt.exe", "terminal"])));
        // ほかの一覧は，点を含む語も表に出る
        assert!(!WORDS.is_hidden(&texts(&["node.js"])));
    }

    #[test]
    fn 除外設定には_その_os_のアプリだけを出す() {
        for name in ["konsole", "org.kde.konsole", "Alacritty"] {
            assert!(belongs_to_other_os(name, false), "{name}");
            assert!(!belongs_to_other_os(name, true), "{name}");
        }
        for name in ["cmd.exe", "Code.EXE"] {
            assert!(!belongs_to_other_os(name, false), "{name}");
            assert!(belongs_to_other_os(name, true), "{name}");
        }
        assert!(belongs_to_other_os("com.apple.Terminal", true));
        assert!(belongs_to_other_os("com.apple.Terminal", false));
        // Linux でも使う名前と，利用者が足した名前は，Linux に出す
        for name in ["com.microsoft.VSCode", "org.mozilla.firefox", "notepad"] {
            assert!(!belongs_to_other_os(name, true), "{name}");
        }
        // 名前の一覧は，core の既定値と合わせる
        let defaults =
            include_str!("../../../../../core/Sources/HajimeDomain/Settings/DefaultSettings.swift")
                .to_lowercase();
        for name in LINUX_APPLICATIONS.iter().chain(MAC_APPLICATIONS) {
            assert!(defaults.contains(&format!("\"{name}\"")), "{name}");
        }
    }

    #[test]
    fn コマンドは_id_で見分けて同じ位置のまま書き換える() {
        const COMMAND_FIELDS: &[Field] = &[
            Field::named("reading", "読み", false),
            Field::named("title", "名前", false),
        ];
        const COMMANDS: ListSpec = ListSpec {
            path: "commands",
            fields: COMMAND_FIELDS,
            ..RULES
        };
        // 同じ読みのコマンドが 2 つある
        let list = json!([
            {"id": "a", "reading": "めも", "title": "メモ帳", "isEnabled": false},
            {"id": "b", "reading": "めも", "title": "ワードパッド"},
        ]);
        assert_eq!(COMMANDS.id_at(Some(&list), 1).as_deref(), Some("b"));
        assert_eq!(COMMANDS.id_at(Some(&list), 2), None);
        let edited = COMMANDS
            .replace_id(Some(&list), "b", &texts(&["めも", "Word"]))
            .expect("書き換えられる");
        assert_eq!(
            edited,
            json!([
                list[0].clone(),
                {"id": "b", "reading": "めも", "title": "Word"},
            ])
        );
        // 1 つ目は id も有効・無効も元のまま
        let first = COMMANDS
            .replace_id(Some(&list), "a", &texts(&["めもちょう", "メモ帳"]))
            .expect("書き換えられる");
        assert_eq!(
            first[0],
            json!({"id": "a", "reading": "めもちょう", "title": "メモ帳", "isEnabled": false})
        );
        assert_eq!(first[1], list[1]);
        // 無い id は書き換えない
        assert_eq!(
            COMMANDS.replace_id(Some(&list), "z", &texts(&["x", "y"])),
            None
        );
        // 見分ける欄が無いので，同じ読みのコマンドを足せる
        let added = COMMANDS.upsert(Some(&list), &texts(&["めも", "ペイント"]));
        assert_eq!(added.as_array().map(Vec::len), Some(3));
    }

    #[test]
    fn 表の中の選ぶ欄はその行のその欄だけを書き換える() {
        let list = json!([
            {"applicationPrefix": "com.apple.Terminal", "profile": "terminal"},
            {"applicationPrefix": "cmd.exe", "profile": "terminal", "extra": 1},
            {"applicationPrefix": "code.exe", "profile": "programming"},
        ]);
        // 表の 0 行目は cmd.exe(macOS のアプリの行は数えない)
        let changed = APPS
            .set_field_at(Some(&list), 0, 1, "direct")
            .expect("書き換えられる");
        assert_eq!(
            changed,
            json!([
                list[0].clone(),
                {"applicationPrefix": "cmd.exe", "profile": "direct", "extra": 1},
                list[2].clone(),
            ])
        );
        // ほかの行と同じ組になっても位置を変えずに書く(macOS の Picker と同じ)
        let same = APPS
            .set_field_at(Some(&list), 1, 1, "terminal")
            .expect("書き換えられる");
        assert_eq!(same[2]["profile"], "terminal");
        assert_eq!(same.as_array().map(Vec::len), Some(3));
        assert_eq!(APPS.set_field_at(Some(&list), 2, 1, "direct"), None);
        assert_eq!(APPS.set_field_at(Some(&list), 0, 5, "direct"), None);
    }

    #[test]
    fn 選んだ行を上と下へ動かす() {
        let list = json!([
            {"applicationPrefix": "a.exe", "profile": "terminal"},
            {"applicationPrefix": "com.apple.Terminal", "profile": "terminal"},
            {"applicationPrefix": "b.exe", "profile": "direct"},
            {"applicationPrefix": "c.exe", "profile": "imeOff"},
        ]);
        // 表の 1 行目(b.exe)を上へ．あいだの macOS のアプリの行は元の位置に残る
        let up = APPS.move_by(Some(&list), 1, -1).expect("動かせる");
        assert_eq!(
            up,
            json!([
                list[2].clone(),
                list[1].clone(),
                list[0].clone(),
                list[3].clone()
            ])
        );
        assert_eq!(
            APPS.items(Some(&up)),
            vec![
                texts(&["b.exe", "direct"]),
                texts(&["a.exe", "terminal"]),
                texts(&["c.exe", "imeOff"]),
            ]
        );
        let down = APPS.move_by(Some(&list), 1, 1).expect("動かせる");
        assert_eq!(down[2], list[3]);
        assert_eq!(down[3], list[2]);
        // 端からは動かせない
        assert_eq!(APPS.move_by(Some(&list), 0, -1), None);
        assert_eq!(APPS.move_by(Some(&list), 2, 1), None);
        assert_eq!(APPS.move_by(None, 0, 1), None);
    }

    #[test]
    fn 書き換えた行は同じ位置に残す() {
        const KEY_FIELDS: &[Field] = &[
            Field::named("state", "状態", false),
            Field::named("key", "キー", false),
        ];
        const KEYMAP: ListSpec = ListSpec {
            path: "keymap",
            fields: KEY_FIELDS,
            empty: "",
            invalid: crate::strings::Text::Fixed(""),
            lowercase: false,
            exclusive_with: None,
        };
        let list = json!([
            {"state": "a", "key": "x", "command": "c1"},
            {"state": "b", "key": "y", "command": "c2"},
            {"state": "c", "key": "z", "command": "c3"},
        ]);
        let edited = KEYMAP
            .replace_at(Some(&list), 0, &texts(&["a", "q"]))
            .expect("書き換えられる");
        assert_eq!(
            edited,
            json!([
                {"state": "a", "key": "q", "command": "c1"},
                list[1].clone(),
                list[2].clone(),
            ])
        );
        // ほかの行と見分ける欄が同じになるなら書き換えない(その行に重ねる)
        assert_eq!(
            RULES.replace_at(
                Some(&json!([{"typed": "teh", "word": "the"}, {"typed": "adn", "word": "and"}])),
                1,
                &texts(&["teh", "THE"])
            ),
            None
        );
    }
}
