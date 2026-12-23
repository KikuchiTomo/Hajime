#![forbid(unsafe_code)]

//! 場面(pages.json の steps)を，時間で切り替わるコマの並びにする．画面には触らない．
//! macOS の OnboardingPlayer(HajimeDomain/Onboarding)と同じ規則で，同じコマになることを design/onboarding/frames.json で確かめる．
//! 場面の文字は見本だけで，利用者の入力は使わない

use super::{Page, Scene, Variable};
use serde_json::{Map, Value};

/// コマの長さ(ミリ秒．tokens の motion.onboarding)
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Pace {
    /// 1 字を打つ間隔
    pub keystroke: f64,
    /// キーを押して見せる時間
    pub press: f64,
    /// 場面を見せておく時間
    pub hold: f64,
    /// 英数入力の文字を打ち始めるまでの間
    pub lead: f64,
    /// 設定の秒数だけ待つ場面の，いちばん短い時間
    pub meter: f64,
}

impl Pace {
    pub fn tokens() -> Self {
        use tokens::motion::onboarding as motion;
        Self {
            keystroke: f64::from(motion::KEYSTROKE),
            press: f64::from(motion::KEY_PRESS),
            hold: f64::from(motion::HOLD),
            lead: f64::from(motion::DIRECT_LEAD),
            meter: f64::from(motion::METER_MINIMUM),
        }
    }
}

/// その瞬間の画面のすべて
#[derive(Debug, Clone, PartialEq, Default)]
pub struct Frame {
    /// 確定した文字
    pub committed: String,
    /// 入力中の文字(| で文節を分け，頭の印で見え方を決める．segments で分ける)
    pub marked: String,
    pub panel: Option<Value>,
    /// 入力位置(入力中の文字の末尾からの字数)
    pub cursor: usize,
    pub mode: Option<String>,
    pub app: Option<String>,
    /// 選んだ範囲(確定した文字の何字目から何字目の前まで)
    pub selection: Option<(usize, usize)>,
    /// 後ろに続く文字
    pub after: String,
    pub caption: String,
    /// キーボードの絵で押しているキー
    pub hit: Option<String>,
    /// 押すキー(共通の名前)
    pub keys: Vec<String>,
    /// キーを押している瞬間(次のコマで結果になる)
    pub down: bool,
    /// 打った 1 字
    pub typed: Option<String>,
    /// 設定の秒数だけ待っている
    pub meter: bool,
    /// 見せる時間(ミリ秒)
    pub duration: f64,
}

impl Frame {
    /// 「キー操作」で，利用者がキーを押すまで待つコマか
    pub fn waits(&self) -> bool {
        self.down || self.typed.is_some()
    }

    pub fn segments(&self) -> Vec<Segment> {
        if self.marked.is_empty() {
            return Vec::new();
        }
        self.marked.split('|').map(Segment::new).collect()
    }

    pub fn panel_kind(&self) -> Option<&str> {
        self.panel.as_ref()?.get("k")?.as_str()
    }
}

/// 入力中の文字の見え方
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Style {
    Reading,
    Converted,
    Focused,
    Corrected,
    /// 誤変換の可能性がある
    Uncertain,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Segment {
    pub text: String,
    pub style: Style,
}

impl Segment {
    fn new(source: &str) -> Self {
        let style = match source.chars().next() {
            Some('_') => Style::Reading,
            Some('*') => Style::Focused,
            Some('~') => Style::Corrected,
            Some('?') => Style::Uncertain,
            _ => {
                return Self {
                    text: source.into(),
                    style: Style::Converted,
                }
            }
        };
        Self {
            text: source[1..].into(),
            style,
        }
    }
}

/// 設定の値を読む関数．「@os」「@dateSlash」などの，設定ではない値も答える
pub type Get<'a> = &'a dyn Fn(&str) -> Option<Value>;

/// 値を，vars の map と when で比べる文字にする(3.0 は「3」)
pub fn key_text(value: &Value) -> String {
    match value {
        Value::String(text) => text.clone(),
        Value::Number(number) => number.as_f64().map_or_else(String::new, |n| format!("{n}")),
        Value::Bool(on) => on.to_string(),
        _ => String::new(),
    }
}

fn matches(scene: &Scene, get: Get) -> bool {
    scene.when.iter().all(|(name, wanted)| {
        let current = get(name).map(|value| key_text(&value)).unwrap_or_default();
        match wanted {
            Value::Array(list) => list.iter().any(|one| key_text(one) == current),
            one => key_text(one) == current,
        }
    })
}

/// 今の設定で見せる場面(when に合う最初のもの)
pub fn scene<'a>(page: &'a Page, get: Get) -> Option<&'a Scene> {
    page.scenes
        .iter()
        .find(|scene| matches(scene, get))
        .or(page.scenes.last())
}

fn variable(page: &Page, get: Get, name: &str) -> Option<Value> {
    match page.vars.get(name) {
        Some(Variable::Fixed { value }) => Some(resolve(page, get, value)),
        Some(Variable::Map { of, map }) => {
            let key = key_text(&get(of)?);
            map.get(&key).map(|value| resolve(page, get, value))
        }
        // 今の値を求められなければ，書式のまま見せる
        Some(Variable::Template { template }) => Some(
            get(&format!("{TEMPLATE}{template}"))
                .unwrap_or_else(|| Value::String(template.clone())),
        ),
        None => get(name),
    }
}

/// 書式を今の値にしたものを読むときの，名前の頭
pub const TEMPLATE: &str = "@template:";

/// {{名前}} を値に置きかえる．文字の全体が {{名前}} なら，値の種類(ウィンドウ・真偽)を保つ
fn resolve(page: &Page, get: Get, value: &Value) -> Value {
    match value {
        Value::String(text) => {
            if let Some(name) = text
                .strip_prefix("{{")
                .and_then(|rest| rest.strip_suffix("}}"))
                .filter(|name| !name.contains('{'))
            {
                return match variable(page, get, name) {
                    Some(Value::Number(number)) => Value::String(key_text(&Value::Number(number))),
                    Some(value) => value,
                    None => Value::Null,
                };
            }
            let mut out = String::new();
            let mut rest = text.as_str();
            while let Some(start) = rest.find("{{") {
                let Some(end) = rest[start..].find("}}") else {
                    break;
                };
                out.push_str(&rest[..start]);
                let name = &rest[start + 2..start + end];
                out.push_str(
                    &variable(page, get, name)
                        .map(|value| key_text(&value))
                        .unwrap_or_default(),
                );
                rest = &rest[start + end + 2..];
            }
            out.push_str(rest);
            Value::String(out)
        }
        Value::Array(list) => {
            Value::Array(list.iter().map(|item| resolve(page, get, item)).collect())
        }
        Value::Object(map) => Value::Object(
            map.iter()
                .map(|(key, item)| (key.clone(), resolve(page, get, item)))
                .collect(),
        ),
        other => other.clone(),
    }
}

/// 途中のコマに残していく状態(押したキーと時間は残さない)
fn next(state: &Frame, duration: f64) -> Frame {
    Frame {
        keys: Vec::new(),
        down: false,
        typed: None,
        meter: false,
        duration,
        ..state.clone()
    }
}

fn text(value: &Value) -> Option<String> {
    match value {
        Value::Null => None,
        value => Some(key_text(value)),
    }
}

/// step に書いた項目だけを state に反映する
fn apply(state: &mut Frame, step: &Map<String, Value>) {
    let has = |name: &str| step.contains_key(name);
    if let Some(value) = step.get("c") {
        state.committed = text(value).unwrap_or_default();
        // 確定したら，書いていないかぎり入力中の文字とウィンドウと選択を消す
        state.marked.clear();
        state.panel = None;
        state.selection = None;
    }
    if let Some(value) = step.get("m") {
        state.marked = text(value).unwrap_or_default();
    }
    if let Some(value) = step.get("p") {
        state.panel = (!value.is_null()).then(|| value.clone());
    }
    if let Some(value) = step.get("cur") {
        state.cursor = value.as_u64().unwrap_or(0) as usize;
    } else if has("m") {
        state.cursor = 0;
    }
    if let Some(value) = step.get("mode") {
        state.mode = text(value);
    }
    if let Some(value) = step.get("app") {
        state.app = text(value);
    }
    if let Some(value) = step.get("sel") {
        state.selection = value.as_array().and_then(|range| {
            let at = |index: usize| range.get(index)?.as_u64().map(|value| value as usize);
            Some((at(0)?, at(1)?))
        });
    }
    if let Some(value) = step.get("after") {
        state.after = text(value).unwrap_or_default();
    }
    if let Some(value) = step.get("cap") {
        state.caption = text(value).unwrap_or_default();
    }
    if let Some(value) = step.get("hit") {
        state.hit = text(value);
    }
}

/// 打った文字の，1 字ずつの途中の形
fn prefixes(text: &str) -> Vec<String> {
    text.char_indices()
        .map(|(index, letter)| text[..index + letter.len_utf8()].to_string())
        .collect()
}

/// 今の設定で見せるコマの並び
pub fn frames(page: &Page, get: Get, pace: &Pace) -> Vec<Frame> {
    let Some(scene) = scene(page, get) else {
        return Vec::new();
    };
    let mut out: Vec<Frame> = Vec::new();
    let mut state = Frame {
        app: page.app.clone(),
        ..Frame::default()
    };
    for raw in &scene.steps {
        let step: Map<String, Value> = raw
            .iter()
            .map(|(key, value)| (key.clone(), resolve(page, get, value)))
            .collect();
        let number = |name: &str| {
            step.get(name)
                .and_then(Value::as_f64)
                .filter(|value| *value > 0.0)
        };
        let string = |name: &str| {
            step.get(name)
                .and_then(text)
                .filter(|text| !text.is_empty())
        };
        let romaji = string("type");
        if let Some(typed) = romaji.clone().or_else(|| string("lit")) {
            let shown = match romaji {
                Some(keys) => readings(&keys),
                None => prefixes(&typed),
            };
            apply(&mut state, &step);
            if !step.contains_key("p") {
                state.panel = None;
            }
            let keyboard = state.panel.as_ref().and_then(|panel| panel.get("k"))
                == Some(&Value::String("kb".into()));
            let before = string("pre").unwrap_or_default();
            let before = before.strip_prefix('_').unwrap_or(&before);
            let behind = string("post").unwrap_or_default();
            let duration = pace.keystroke * number("slow").unwrap_or(1.0);
            for (reading, key) in shown.iter().zip(typed.chars()) {
                state.marked = format!("_{before}{reading}{behind}");
                state.cursor = behind.chars().count();
                state.hit = keyboard.then(|| key.to_uppercase().collect());
                out.push(Frame {
                    typed: Some(key.into()),
                    ..next(&state, duration)
                });
            }
            if let Some(duration) = number("ms") {
                out.push(next(&state, duration));
            }
            continue;
        }
        if let Some(typed) = string("dt") {
            let base = step
                .get("c")
                .and_then(text)
                .unwrap_or_else(|| state.committed.clone());
            apply(&mut state, &step);
            state.committed = base.clone();
            out.push(next(&state, pace.lead));
            for (shown, key) in prefixes(&typed).iter().zip(typed.chars()) {
                state.committed = format!("{base}{shown}");
                out.push(Frame {
                    typed: Some(key.into()),
                    ..next(&state, pace.keystroke)
                });
            }
            if let Some(duration) = number("ms") {
                out.push(next(&state, duration));
            }
            continue;
        }
        if let Some(name) = string("meter") {
            apply(&mut state, &step);
            let seconds = get(&name).and_then(|value| value.as_f64()).unwrap_or(0.0);
            // 0.1 × 1000 のような端数を落とす
            let duration = (seconds * 1000.0).round().max(pace.meter);
            out.push(Frame {
                meter: true,
                ..next(&state, duration)
            });
            continue;
        }
        if let Some(duration) = number("wait") {
            out.push(next(&state, duration));
            continue;
        }
        let duration = number("ms").unwrap_or(pace.hold);
        let keys: Vec<String> = match step.get("key") {
            Some(Value::Array(list)) => list.iter().filter_map(text).collect(),
            Some(value) => text(value).into_iter().collect(),
            None => Vec::new(),
        };
        if !keys.is_empty() {
            let mut pressing = next(&state, pace.press);
            if let Some(caption) = step.get("cap").and_then(text) {
                pressing.caption = caption;
            }
            pressing.keys = keys.clone();
            pressing.down = true;
            out.push(pressing);
        }
        apply(&mut state, &step);
        out.push(Frame {
            keys,
            ..next(&state, duration)
        });
    }
    adapt(out, page, get)
}

/// 既定の表示はツリー表示なので，一覧で書いた候補もツリー表示にする(設定が一覧ならそのまま)．
/// ツリー表示では変換した直後に文節を選んでいるので，次の候補へは，もう 1 回多く下へ移る
fn adapt(list: Vec<Frame>, page: &Page, get: Get) -> Vec<Frame> {
    let presentation = get("candidatePresentation").map(|value| key_text(&value));
    if page.keep_list || presentation.as_deref() != Some("automatic") {
        return list;
    }
    let mut reading = String::new();
    // 前のツリー表示で，文節を選んでいたか
    let mut previous: Option<bool> = None;
    let mut out: Vec<Frame> = Vec::new();
    for mut frame in list {
        if let Some(read) = frame.marked.strip_prefix('_') {
            if !read.contains('|') {
                reading = read.to_string();
            }
        }
        let selected = frame
            .panel
            .as_ref()
            .and_then(|panel| panel.get("s"))
            .and_then(Value::as_i64)
            .and_then(|index| usize::try_from(index).ok());
        match (frame.panel_kind(), selected) {
            (None, _) => previous = None,
            (Some("list"), Some(selected)) if !frame.marked.is_empty() => {
                let segments = frame.segments();
                let focus = segments
                    .iter()
                    .position(|segment| segment.style == Style::Focused)
                    .unwrap_or(0);
                let Some(Value::Object(mut panel)) = frame.panel.take() else {
                    continue;
                };
                let first = panel
                    .get("a")
                    .and_then(|list| list.get(0))
                    .and_then(Value::as_str);
                let on_trunk = selected == 0
                    && first == Some(segments[focus].text.as_str())
                    && previous != Some(false)
                    && !frame.keys.iter().any(|key| key == "Down");
                let position = panel.get("pos").and_then(Value::as_u64).unwrap_or(1) as usize;
                // 本物の文字種(v)が書いてあれば，そのまま使う
                if !panel.contains_key("v")
                    && segments.len() == 1
                    && !reading.is_empty()
                    && reading.chars().all(is_hiragana)
                {
                    panel.insert("v".into(), serde_json::json!([reading, katakana(&reading)]));
                }
                panel.insert("k".into(), "tree".into());
                panel.insert("f".into(), focus.into());
                panel.insert("lv".into(), if on_trunk { "trunk" } else { "cand" }.into());
                panel.insert(
                    "seg".into(),
                    segments.into_iter().map(|segment| segment.text).collect(),
                );
                frame.panel = Some(Value::Object(panel));
                if frame.keys == ["Down"] && previous == Some(true) {
                    // 前のページの候補も通る
                    frame.keys = vec!["Down".into(); selected + position];
                    if let Some(last) = out.last_mut().filter(|last| last.down) {
                        last.keys = frame.keys.clone();
                    }
                }
                if !frame.down {
                    previous = Some(on_trunk);
                }
            }
            _ => {}
        }
        out.push(frame);
    }
    out
}

fn is_hiragana(letter: char) -> bool {
    matches!(letter, 'ぁ'..='ゖ' | 'ー')
}

fn katakana(reading: &str) -> String {
    reading
        .chars()
        .map(|letter| match letter {
            'ぁ'..='ゖ' => char::from_u32(letter as u32 + 0x60).unwrap_or(letter),
            other => other,
        })
        .collect()
}

/// 動きを減らすときに見せるコマ: 見出しごとの，内容の分かる最後のコマ．見出しが無ければ最後の 1 コマ
pub fn stills(list: &[Frame]) -> Vec<usize> {
    let mut out = Vec::new();
    let mut best: Option<usize> = None;
    for (index, frame) in list.iter().enumerate() {
        if !frame.caption.is_empty() && !frame.down {
            // 同じ見出しの中では，ウィンドウの出ているコマを残す
            best = match best {
                Some(kept) if list[kept].panel.is_some() && frame.panel.is_none() => Some(kept),
                _ => Some(index),
            };
        }
        let ends = list
            .get(index + 1)
            .is_none_or(|next| next.caption != frame.caption);
        if ends {
            out.extend(best.take());
        }
    }
    if out.is_empty() && !list.is_empty() {
        out.push(list.len() - 1);
    }
    out
}

// MARK: - ローマ字

/// 子音(と拗音)の行．5 つは あ・い・う・え・お の段(空なら無い)
const ROWS: &[(&str, [&str; 5])] = &[
    ("", ["あ", "い", "う", "え", "お"]),
    ("k", ["か", "き", "く", "け", "こ"]),
    ("s", ["さ", "し", "す", "せ", "そ"]),
    ("t", ["た", "ち", "つ", "て", "と"]),
    ("n", ["な", "に", "ぬ", "ね", "の"]),
    ("h", ["は", "ひ", "ふ", "へ", "ほ"]),
    ("m", ["ま", "み", "む", "め", "も"]),
    ("y", ["や", "", "ゆ", "いぇ", "よ"]),
    ("r", ["ら", "り", "る", "れ", "ろ"]),
    ("w", ["わ", "うぃ", "う", "うぇ", "を"]),
    ("g", ["が", "ぎ", "ぐ", "げ", "ご"]),
    ("z", ["ざ", "じ", "ず", "ぜ", "ぞ"]),
    ("d", ["だ", "ぢ", "づ", "で", "ど"]),
    ("b", ["ば", "び", "ぶ", "べ", "ぼ"]),
    ("p", ["ぱ", "ぴ", "ぷ", "ぺ", "ぽ"]),
    ("f", ["ふぁ", "ふぃ", "ふ", "ふぇ", "ふぉ"]),
    ("v", ["ゔぁ", "ゔぃ", "ゔ", "ゔぇ", "ゔぉ"]),
    ("j", ["じゃ", "じ", "じゅ", "じぇ", "じょ"]),
    ("l", ["ぁ", "ぃ", "ぅ", "ぇ", "ぉ"]),
    ("x", ["ぁ", "ぃ", "ぅ", "ぇ", "ぉ"]),
    ("sh", ["しゃ", "し", "しゅ", "しぇ", "しょ"]),
    ("ch", ["ちゃ", "ち", "ちゅ", "ちぇ", "ちょ"]),
    ("ts", ["つぁ", "つぃ", "つ", "つぇ", "つぉ"]),
    ("th", ["てゃ", "てぃ", "てゅ", "てぇ", "てょ"]),
    ("dh", ["でゃ", "でぃ", "でゅ", "でぇ", "でょ"]),
    ("ky", ["きゃ", "きぃ", "きゅ", "きぇ", "きょ"]),
    ("sy", ["しゃ", "しぃ", "しゅ", "しぇ", "しょ"]),
    ("ty", ["ちゃ", "ちぃ", "ちゅ", "ちぇ", "ちょ"]),
    ("ny", ["にゃ", "にぃ", "にゅ", "にぇ", "にょ"]),
    ("hy", ["ひゃ", "ひぃ", "ひゅ", "ひぇ", "ひょ"]),
    ("my", ["みゃ", "みぃ", "みゅ", "みぇ", "みょ"]),
    ("ry", ["りゃ", "りぃ", "りゅ", "りぇ", "りょ"]),
    ("gy", ["ぎゃ", "ぎぃ", "ぎゅ", "ぎぇ", "ぎょ"]),
    ("zy", ["じゃ", "じぃ", "じゅ", "じぇ", "じょ"]),
    ("jy", ["じゃ", "じぃ", "じゅ", "じぇ", "じょ"]),
    ("dy", ["ぢゃ", "ぢぃ", "ぢゅ", "ぢぇ", "ぢょ"]),
    ("by", ["びゃ", "びぃ", "びゅ", "びぇ", "びょ"]),
    ("py", ["ぴゃ", "ぴぃ", "ぴゅ", "ぴぇ", "ぴょ"]),
    ("ly", ["ゃ", "ぃ", "ゅ", "ぇ", "ょ"]),
    ("xy", ["ゃ", "ぃ", "ゅ", "ぇ", "ょ"]),
];
const VOWELS: [char; 5] = ['a', 'i', 'u', 'e', 'o'];
/// 行に無いもの
const SPECIAL: &[(&str, &str)] = &[
    ("nn", "ん"),
    ("n'", "ん"),
    ("ltu", "っ"),
    ("xtu", "っ"),
    ("-", "ー"),
];

fn kana_of(romaji: &str) -> Option<&'static str> {
    if let Some((_, kana)) = SPECIAL.iter().find(|(keys, _)| *keys == romaji) {
        return Some(kana);
    }
    let vowel = romaji.chars().last()?;
    let column = VOWELS.iter().position(|candidate| *candidate == vowel)?;
    let consonant = &romaji[..romaji.len() - vowel.len_utf8()];
    ROWS.iter()
        .find(|(row, _)| *row == consonant)
        .map(|(_, kana)| kana[column])
        .filter(|kana| !kana.is_empty())
}

/// romaji で始まる綴りがあるか(まだ打ち続けられるか)
fn continues(romaji: &str) -> bool {
    let longer = |keys: &str| keys.len() > romaji.len() && keys.starts_with(romaji);
    SPECIAL.iter().any(|(keys, _)| longer(keys))
        || ROWS.iter().any(|(row, kana)| {
            VOWELS
                .iter()
                .zip(kana)
                .any(|(vowel, kana)| !kana.is_empty() && longer(&format!("{row}{vowel}")))
        })
}

/// keys を 1 つずつ打ったときの，組み立て中の読み(打ちかけのローマ字を含む．macOS の DemoScripts.readings)
pub fn readings(keys: &str) -> Vec<String> {
    let mut done = String::new();
    let mut pending = String::new();
    keys.chars()
        .map(|key| {
            pending.push(key);
            loop {
                if let Some(kana) = kana_of(&pending) {
                    done.push_str(kana);
                    pending.clear();
                    break;
                }
                if continues(&pending) {
                    break;
                }
                let mut chars = pending.chars();
                let Some(first) = chars.next() else { break };
                let rest: String = chars.collect();
                match rest.chars().next() {
                    // n のあとに母音・y・n 以外が来たら「ん」
                    Some(second) if first == 'n' && !"aiueoyn'".contains(second) => {
                        done.push('ん');
                    }
                    // 同じ子音が続いたら「っ」
                    Some(second) if first == second && !VOWELS.contains(&first) => {
                        done.push('っ');
                    }
                    // 綴りにならない字はそのまま
                    _ => done.push(first),
                }
                pending = rest;
                if pending.is_empty() {
                    break;
                }
            }
            format!("{done}{pending}")
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::onboarding::{Guide, Setting, SettingKind};
    use serde_json::json;
    use std::collections::{BTreeMap, BTreeSet};

    type Values = BTreeMap<String, Value>;

    /// コマの正解．規則か場面を変えたら HAJIME_WRITE_ONBOARDING_FRAMES=1 cargo test -p settings onboarding で作り直す
    const FRAMES: &str = "../../../../design/onboarding/frames.json";

    /// 設定が選べる値(先頭がこのテストの初めの値)
    fn choices(setting: &Setting) -> Vec<Value> {
        match setting.kind {
            SettingKind::Toggle => vec![json!(true), json!(false)],
            SettingKind::Pick => setting
                .options
                .iter()
                .map(|option| json!(option.value))
                .collect(),
            SettingKind::Num => vec![json!(setting.min), json!(setting.max)],
            SettingKind::List | SettingKind::Note => vec![],
        }
    }

    /// ページの場面が読む値と，それぞれの選べる値
    fn inputs(guide: &Guide, page: &Page) -> BTreeMap<String, Vec<Value>> {
        let mut names: BTreeSet<String> = BTreeSet::new();
        let mut inputs = BTreeMap::new();
        for scene in &page.scenes {
            names.extend(scene.when.keys().cloned());
            for step in &scene.steps {
                names.extend(step.get("meter").and_then(text));
            }
            let source = serde_json::to_string(&scene.steps).unwrap();
            for part in source.split("{{").skip(1) {
                names.extend(part.split("}}").next().map(String::from));
            }
        }
        for name in page.vars.keys() {
            names.remove(name);
        }
        for variable in page.vars.values() {
            if let Variable::Map { of, map } = variable {
                let number = |key: &String| key.parse::<f64>().ok().map(|value| json!(value));
                let numbers: Option<Vec<Value>> = map.keys().map(number).collect();
                match numbers {
                    Some(numbers) => {
                        inputs.insert(of.clone(), numbers);
                    }
                    None => {
                        names.insert(of.clone());
                    }
                }
            }
        }
        names.insert("candidatePresentation".into());
        for name in names {
            let values = match name.as_str() {
                "@os" => vec![json!("win"), json!("mac")],
                "@dateSlash" => vec![json!("2026/12/22")],
                "@dateHyphen" => vec![json!("2026-12-22")],
                "@dateKanji" => vec![json!("2026年12月22日")],
                name => choices(&guide.settings[name]),
            };
            inputs.entry(name).or_insert(values);
        }
        inputs
    }

    /// 初めの値と，1 つずつ値を変えたもの
    fn cases(guide: &Guide, page: &Page) -> Vec<Values> {
        let inputs = inputs(guide, page);
        let base: Values = inputs
            .iter()
            .map(|(name, values)| (name.clone(), values[0].clone()))
            .collect();
        let mut cases = vec![base.clone()];
        for (name, values) in &inputs {
            for value in &values[1..] {
                let mut case = base.clone();
                case.insert(name.clone(), value.clone());
                cases.push(case);
            }
        }
        cases
    }

    fn play(page: &Page, values: &Values, pace: &Pace) -> Vec<Frame> {
        frames(page, &|name| values.get(name).cloned(), pace)
    }

    fn fields(frame: &Frame) -> Map<String, Value> {
        let Value::Object(map) = json!({
            "c": frame.committed, "m": frame.marked, "p": frame.panel, "cur": frame.cursor, "mode": frame.mode,
            "app": frame.app, "sel": frame.selection, "after": frame.after, "cap": frame.caption, "hit": frame.hit,
            "keys": frame.keys, "down": frame.down, "typed": frame.typed, "meter": frame.meter, "ms": frame.duration,
        }) else {
            unreachable!()
        };
        map
    }

    /// 前のコマから変わった項目だけを書く
    fn delta(frames: &[Frame]) -> Vec<Value> {
        let mut previous = fields(&Frame::default());
        frames
            .iter()
            .map(|frame| {
                let current = fields(frame);
                let changed: Map<String, Value> = current
                    .iter()
                    .filter(|(key, value)| !crate::model::same(&previous[key.as_str()], value))
                    .map(|(key, value)| (key.clone(), value.clone()))
                    .collect();
                previous = current;
                Value::Object(changed)
            })
            .collect()
    }

    fn golden(guide: &Guide) -> String {
        let pace = Pace::tokens();
        let mut lines = Vec::new();
        // 章の一覧には場面が無い
        for page in guide.pages.iter().filter(|page| !page.scenes.is_empty()) {
            let mut seen: Vec<Vec<Value>> = Vec::new();
            for values in cases(guide, page) {
                let list = play(page, &values, &pace);
                assert!(!list.is_empty(), "{}", page.id);
                let shown = delta(&list);
                // 初めの値と同じコマになる値は書かない
                if seen.contains(&shown) {
                    continue;
                }
                lines.push(
                    json!({"page": page.id, "values": values, "stills": stills(&list), "frames": shown})
                        .to_string(),
                );
                seen.push(shown);
            }
        }
        let pace = json!({"keystroke": pace.keystroke, "press": pace.press, "hold": pace.hold, "lead": pace.lead, "meter": pace.meter});
        format!(
            "{{\"pace\":{pace},\"cases\":[\n{}\n]}}\n",
            lines.join(",\n")
        )
    }

    #[test]
    fn コマの並びは正解と同じ() {
        let guide = Guide::load().unwrap();
        let text = golden(&guide);
        let path = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join(FRAMES);
        if std::env::var_os("HAJIME_WRITE_ONBOARDING_FRAMES").is_some() {
            std::fs::write(&path, &text).unwrap();
        }
        let expected = std::fs::read_to_string(&path).unwrap();
        for (line, (actual, expected)) in text.lines().zip(expected.lines()).enumerate() {
            assert_eq!(actual, expected, "{} 行目", line + 1);
        }
        assert_eq!(text.len(), expected.len());
    }

    #[test]
    fn 場面に値の入っていない所が残らない() {
        let guide = Guide::load().unwrap();
        for page in &guide.pages {
            for values in cases(&guide, page) {
                for frame in play(page, &values, &Pace::tokens()) {
                    let shown = serde_json::to_string(&fields(&frame)).unwrap();
                    assert!(!shown.contains("{{"), "{}: {shown}", page.id);
                    assert!(frame.duration > 0.0, "{}", page.id);
                }
            }
        }
    }

    #[test]
    fn 一覧で書いた候補をツリー表示にし_下へ移る回数を合わせる() {
        let guide = Guide::load().unwrap();
        let page = &guide.pages[guide.page_index("both").unwrap()];
        let values = |presentation: &str| -> Values {
            [
                ("candidatePresentation".to_string(), json!(presentation)),
                ("englishWordCandidates".to_string(), json!(true)),
                ("commonEnglishWordPosition".to_string(), json!(3)),
            ]
            .into()
        };
        let tree = play(page, &values("automatic"), &Pace::tokens());
        let last = tree.last().unwrap();
        assert_eq!(last.panel_kind(), Some("tree"));
        assert_eq!(last.marked, "*pianoで");
        assert_eq!(last.keys, ["Down", "Down"]);
        let list = play(page, &values("list"), &Pace::tokens());
        assert_eq!(list.last().unwrap().panel_kind(), Some("list"));
        assert_eq!(list.last().unwrap().keys, ["Down"]);
    }

    #[test]
    fn 動きを減らすときは見出しごとに_1_コマを見せる() {
        let guide = Guide::load().unwrap();
        let page = &guide.pages[guide.page_index("theme").unwrap()];
        let values: Values = [("candidatePresentation".to_string(), json!("automatic"))].into();
        let list = play(page, &values, &Pace::tokens());
        let shown = stills(&list);
        assert_eq!(shown.len(), 1);
        assert!(list[shown[0]].panel.is_some());
    }

    #[test]
    fn ローマ字は打ちかけのまま見せる() {
        assert_eq!(
            readings("kyouha"),
            ["k", "ky", "きょ", "きょう", "きょうh", "きょうは"]
        );
        assert_eq!(readings("nihongo")[5], "にほんg");
        assert_eq!(readings("minnna").last().unwrap(), "みんな");
        assert_eq!(readings("konnichiha").last().unwrap(), "こんいちは");
        assert_eq!(readings("10inti").last().unwrap(), "10いんち");
    }
}
