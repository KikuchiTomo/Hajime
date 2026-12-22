#![forbid(unsafe_code)]

//! エンジンにつながるのを待つあいだに打ったキーの扱い(Linux の apps/linux/fcitx5/bridge/src/session.rs と同じ考え方)
//!
//! 待つあいだのキーをアプリに渡すと，語の途中でつながったときに，打ったままの英字と日本語が 1 つの語の中で混ざる
//! (「kyou…」の k だけがアプリに入り，続きが「よう…」と読まれる)．日本語入力で使っていたと分かっていれば，キーを溜めて
//! 打ったままの文字を組み立て中の文字として見せ，つながったら溜めた順にエンジンへ送る．分からなければ(新しい窓で，まだ一度も
//! つながっていない)短いあいだだけ溜める．エンジンが動いていれば，そのあいだにつながってモードが分かり，英数入力なら打ったままの文字になる．
//! 溜めずにアプリに渡した語は，途中でつながっても，区切りがつくまで組み立てを始めない

use ipc::{Key, KeyInput};
use std::time::{Duration, Instant};

/// 溜めておく時間の上限．過ぎたら，打ったままの文字を確定し，つながるまではアプリに渡す
const LIMIT: Duration = Duration::from_secs(10);
/// 日本語入力か分からない欄で溜めておく時間の上限．エンジンが動いていれば，つながるのに十分な長さにする
const UNKNOWN_LIMIT: Duration = Duration::from_secs(1);
/// 溜めるキーの数の上限
const MAXIMUM_KEYS: usize = 512;
/// アプリに渡した文字のあと，打鍵がこれだけ空いたら区切りとみなす
const PAUSE: Duration = Duration::from_secs(1);

#[derive(Debug, Default)]
pub struct Hold {
    keys: Vec<KeyInput>,
    /// 溜め始めた時刻と，溜めておく時間
    since: Option<(Instant, Duration)>,
    /// 溜めても間に合わなかった．つながるまでは溜めない
    gave_up: bool,
    /// アプリに渡している語の，最後の文字の時刻
    passed_at: Option<Instant>,
}

/// つながる前に分かる，欄の入力モード
#[derive(Debug, PartialEq, Eq, Clone, Copy)]
pub enum Expected {
    Japanese,
    /// 英数入力か，「IME を使わない」のアプリ
    Direct,
    Unknown,
}

/// 待っているあいだのキーの扱い
#[derive(Debug, PartialEq, Eq, Clone, Copy)]
pub enum Waiting {
    /// 溜める．つながったら，打った順にエンジンへ送る
    Hold,
    /// 溜めた分を打ったままの文字で確定し，キーをアプリに渡す
    Release,
    /// アプリに渡す
    Pass,
}

/// キーが入れる文字．Ctrl か Alt を押したキーと，文字を入れないキーは None
fn text(input: &KeyInput) -> Option<&str> {
    if input.modifiers.control || input.modifiers.alt {
        return None;
    }
    match &input.key {
        Key::Character { text } => Some(text),
        Key::Space => Some(" "),
        _ => None,
    }
}

/// 語を打っているキーか(空白でない文字)
pub(crate) fn is_letter(input: &KeyInput) -> bool {
    input.key != Key::Space && text(input).is_some()
}

/// 打ったままの文字
pub(crate) fn typed<'a>(keys: impl IntoIterator<Item = &'a KeyInput>) -> String {
    let mut typed = String::new();
    for key in keys {
        if key.key == Key::Backspace {
            typed.pop();
        } else if let Some(text) = text(key) {
            typed.push_str(text);
        }
    }
    typed
}

impl Hold {
    pub fn is_empty(&self) -> bool {
        self.keys.is_empty()
    }

    /// エンジンにつながっていないときのキーを，どうするか．expected は，つながる前に分かる欄の入力モード．
    /// 同じキーで何度尋ねても，push しないうちは同じ答えになる
    pub fn decide(&self, input: &KeyInput, expected: Expected) -> Waiting {
        if self.keys.is_empty() {
            let starts = expected != Expected::Direct && !self.gave_up && self.passed_at.is_none();
            return if starts && is_letter(input) {
                Waiting::Hold
            } else {
                Waiting::Pass
            };
        }
        let edits = text(input).is_some()
            || (matches!(input.key, Key::Backspace | Key::Enter) && plain(input));
        // 確定(Enter)のあと何も打っていないときの Enter・Backspace・空白は，アプリが行う編集(改行・確定した字を消す)．
        // 溜めてもエンジンは使わないので，溜めた分を先に入れてからアプリに渡す
        let edits = edits && (is_letter(input) || self.typed_since_commit() > 0);
        if edits && self.keys.len() < MAXIMUM_KEYS {
            Waiting::Hold
        } else {
            Waiting::Release
        }
    }

    pub fn push(&mut self, input: KeyInput, expected: Expected, now: Instant) {
        let limit = if expected == Expected::Unknown {
            UNKNOWN_LIMIT
        } else {
            LIMIT
        };
        self.since.get_or_insert((now, limit));
        self.keys.push(input);
        // 打った文字を全部消したら，何も打っていないのと同じにする
        if self.shown().is_empty() {
            self.clear();
        }
    }

    /// 組み立て中の文字として見せる，打ったままの文字
    pub fn shown(&self) -> String {
        typed(&self.keys)
    }

    /// 最後の Enter のあとに打って，まだ消していない文字の数
    fn typed_since_commit(&self) -> usize {
        self.keys.iter().fold(0usize, |count, key| match key.key {
            Key::Enter => 0,
            Key::Backspace => count.saturating_sub(1),
            _ => count + usize::from(text(key).is_some()),
        })
    }

    /// 待つ時間を過ぎたか
    pub fn is_expired(&self, now: Instant) -> bool {
        self.since
            .is_some_and(|(since, limit)| now.saturating_duration_since(since) >= limit)
    }

    /// 待つ時間を過ぎたので，つながるまで溜めないことにする．打ったままの文字を確定した語の途中なので，区切りまではアプリに渡す
    pub fn give_up(&mut self, now: Instant) {
        self.clear();
        self.gave_up = true;
        self.passed_at = Some(now);
    }

    /// 溜めたキーを忘れる(確定したとき・ほかの欄に移ったとき)
    pub fn clear(&mut self) {
        self.keys.clear();
        self.since = None;
    }

    /// 入力先の欄が替わった
    pub fn reset(&mut self) {
        self.clear();
        self.passed_at = None;
    }

    /// つながった．溜めたキーを，エンジンに送るために取り出す
    pub fn connected(&mut self) -> Vec<KeyInput> {
        self.gave_up = false;
        self.since = None;
        std::mem::take(&mut self.keys)
    }

    /// 送っている途中で，アプリに渡すキーがあった．残りは，アプリがそのキーを処理してから送る
    pub fn resume_later(&mut self, rest: Vec<KeyInput>) {
        self.keys = rest;
    }

    /// キーをアプリに渡した(エンジンにつながっていないあいだ)
    pub fn passed(&mut self, input: &KeyInput, now: Instant) {
        self.passed_at = is_letter(input).then_some(now);
    }

    /// つながったあとも，アプリに渡している語の途中なので，このキーも渡すか．区切り(文字でないキーか，打鍵の間)がつけば渡さない
    pub fn continues_passing(&mut self, input: &KeyInput, now: Instant) -> bool {
        let Some(at) = self.passed_at else {
            return false;
        };
        if is_letter(input) && now.saturating_duration_since(at) < PAUSE {
            self.passed_at = Some(now);
            true
        } else {
            self.passed_at = None;
            false
        }
    }
}

fn plain(input: &KeyInput) -> bool {
    !input.modifiers.shift && !input.modifiers.control && !input.modifiers.alt
}

#[cfg(test)]
mod tests {
    use super::*;
    use ipc::Modifiers;

    fn key(key: Key) -> KeyInput {
        KeyInput {
            key,
            modifiers: Modifiers {
                shift: false,
                control: false,
                alt: false,
            },
            key_label: None,
            is_keypad: false,
            pressed_at: None,
            is_repeat: None,
            sets_mode: None,
        }
    }

    fn letter(text: &str) -> KeyInput {
        key(Key::Character { text: text.into() })
    }

    fn typed(hold: &mut Hold, text: &str, now: Instant) {
        for character in text.chars() {
            let input = letter(&character.to_string());
            assert_eq!(hold.decide(&input, Expected::Japanese), Waiting::Hold);
            hold.push(input, Expected::Japanese, now);
        }
    }

    #[test]
    fn 日本語入力で使っていた欄では溜めてつながったら順に送る() {
        let now = Instant::now();
        let mut hold = Hold::default();
        typed(&mut hold, "kyou", now);
        assert_eq!(hold.shown(), "kyou");
        // 変換と確定のキーも，打った順に送る
        for held in [Key::Space, Key::Enter] {
            assert_eq!(
                hold.decide(&key(held.clone()), Expected::Japanese),
                Waiting::Hold
            );
            hold.push(key(held), Expected::Japanese, now);
        }
        let keys = hold.connected();
        assert_eq!(keys.len(), 6);
        assert_eq!(keys[0].key, Key::Character { text: "k".into() });
        assert_eq!(keys[5].key, Key::Enter);
        assert!(hold.is_empty());
        assert!(!hold.continues_passing(&letter("h"), now));
    }

    /// 溜めたキーの並びを，文字はそのまま，ほかは記号で書く
    fn order(keys: &[KeyInput]) -> String {
        keys.iter()
            .map(|key| match &key.key {
                Key::Character { text } => text.clone(),
                Key::Space => "_".into(),
                Key::Enter => "!".into(),
                Key::Backspace => "<".into(),
                other => format!("{other:?}"),
            })
            .collect()
    }

    /// 打鍵を順に渡し，溜めたものと，アプリに渡るもの(先に入れる打ったままの文字と，渡すキー)に分ける
    fn play(hold: &mut Hold, keys: Vec<KeyInput>, now: Instant) -> String {
        let mut application = String::new();
        for input in keys {
            match hold.decide(&input, Expected::Japanese) {
                Waiting::Hold => hold.push(input, Expected::Japanese, now),
                Waiting::Release => {
                    application += &hold.shown();
                    application += &order(std::slice::from_ref(&input));
                    hold.clear();
                    hold.passed(&input, now);
                }
                Waiting::Pass => {
                    application += &order(std::slice::from_ref(&input));
                    hold.passed(&input, now);
                }
            }
        }
        application
    }

    fn keys(text: &str) -> Vec<KeyInput> {
        text.chars()
            .map(|character| match character {
                '_' => key(Key::Space),
                '!' => key(Key::Enter),
                '<' => key(Key::Backspace),
                '←' => key(Key::Left),
                _ => letter(&character.to_string()),
            })
            .collect()
    }

    #[test]
    fn 確定と消すキーを挟んでも打った順のまま送る() {
        let now = Instant::now();
        for typed in ["kyou!ha_!", "kyoo<u_!desu!", "ka<<ki", "kyou_<!"] {
            let mut hold = Hold::default();
            assert_eq!(play(&mut hold, keys(typed), now), "", "{typed}");
            let sent = order(&hold.connected());
            // 全部消したところまでは，何も打っていないのと同じ
            assert_eq!(sent, typed.trim_start_matches("ka<<"), "{typed}");
        }
    }

    #[test]
    fn アプリが使うキーが来たら溜めた分を先に入れて順を保つ() {
        let now = Instant::now();
        // 矢印・確定のあとの改行・確定した字を消す Backspace・確定のあとの空白
        for (typed, application) in [
            ("ka←", "kaLeft"),
            ("ka!!", "ka!"),
            ("ka!<", "ka<"),
            ("ka!_", "ka_"),
            ("ka!s<<", "ka<"),
        ] {
            let mut hold = Hold::default();
            assert_eq!(play(&mut hold, keys(typed), now), application, "{typed}");
            assert!(hold.is_empty());
        }
        // 渡したあとに打った文字は，また溜める(語の途中ではない)
        let mut hold = Hold::default();
        assert_eq!(play(&mut hold, keys("ka←ki"), now), "kaLeft");
        assert_eq!(order(&hold.connected()), "ki");
    }

    #[test]
    fn ほかの窓に移ったら忘れ_移った先では初めから溜める() {
        let now = Instant::now();
        let mut hold = Hold::default();
        typed(&mut hold, "kyo", now);
        // 見せていた文字は，呼ぶ側が shown のとおりに元の欄へ入れる
        assert_eq!(hold.shown(), "kyo");
        hold.reset();
        assert!(hold.is_empty());
        typed(&mut hold, "ka", now);
        assert_eq!(order(&hold.connected()), "ka");
    }

    #[test]
    fn 日本語入力か分からない新しい窓では短いあいだだけ溜める() {
        let now = Instant::now();
        let mut hold = Hold::default();
        let first = letter("k");
        assert_eq!(hold.decide(&first, Expected::Unknown), Waiting::Hold);
        hold.push(first, Expected::Unknown, now);
        assert!(!hold.is_expired(now + UNKNOWN_LIMIT / 2));
        assert!(hold.is_expired(now + UNKNOWN_LIMIT));
        // つながれば，頭の文字から送る
        assert_eq!(order(&hold.connected()), "k");
    }

    #[test]
    fn 送っている途中でアプリに渡すキーがあれば残りをあとで送る() {
        let now = Instant::now();
        let mut hold = Hold::default();
        play(&mut hold, keys("abc!de"), now);
        let mut sent = hold.connected();
        hold.resume_later(sent.split_off(4));
        assert!(!hold.is_expired(now + LIMIT * 2));
        assert_eq!(order(&hold.connected()), "de");
    }

    #[test]
    fn 打った文字を全部消したら何も打っていないのと同じ() {
        let now = Instant::now();
        let mut hold = Hold::default();
        typed(&mut hold, "ka", now);
        hold.push(key(Key::Backspace), Expected::Japanese, now);
        assert_eq!(hold.shown(), "k");
        hold.push(key(Key::Backspace), Expected::Japanese, now);
        assert!(hold.is_empty());
        assert!(!hold.is_expired(now + LIMIT));
        // もう消す文字が無いので，次の Backspace はアプリに渡す
        assert_eq!(
            hold.decide(&key(Key::Backspace), Expected::Japanese),
            Waiting::Pass
        );
    }

    #[test]
    fn 文字でないキーはアプリに渡し溜めた分は打ったまま確定する() {
        let now = Instant::now();
        let mut hold = Hold::default();
        for passed in [Key::Enter, Key::Space, Key::Left, Key::Backspace] {
            assert_eq!(hold.decide(&key(passed), Expected::Japanese), Waiting::Pass);
        }
        let mut copy = letter("c");
        copy.modifiers.control = true;
        assert_eq!(hold.decide(&copy, Expected::Japanese), Waiting::Pass);
        typed(&mut hold, "ka", now);
        for releases in [copy, key(Key::Left), key(Key::Escape), key(Key::Tab)] {
            assert_eq!(hold.decide(&releases, Expected::Japanese), Waiting::Release);
        }
    }

    #[test]
    fn 間に合わなければつながるまで溜めず_つながっても語の途中では始めない() {
        let now = Instant::now();
        let mut hold = Hold::default();
        typed(&mut hold, "kyo", now);
        assert!(!hold.is_expired(now + LIMIT / 2));
        let late = now + LIMIT;
        assert!(hold.is_expired(late));
        hold.give_up(late);
        assert_eq!(hold.decide(&letter("u"), Expected::Japanese), Waiting::Pass);
        hold.passed(&letter("u"), late);
        // 語の途中でつながった
        assert!(hold.connected().is_empty());
        assert!(hold.continues_passing(&letter("h"), late));
        assert!(!hold.continues_passing(&key(Key::Enter), late));
        assert!(!hold.continues_passing(&letter("k"), late));
    }

    #[test]
    fn 渡した語の途中では始めず_打鍵が空いたら始める() {
        let now = Instant::now();
        let mut hold = Hold::default();
        assert_eq!(hold.decide(&letter("k"), Expected::Direct), Waiting::Pass);
        hold.passed(&letter("k"), now);
        // 渡している語の途中で日本語入力だと分かっても，途中からは溜めない
        assert_eq!(hold.decide(&letter("y"), Expected::Japanese), Waiting::Pass);
        hold.connected();
        assert!(hold.continues_passing(&letter("y"), now + PAUSE / 2));
        assert!(!hold.continues_passing(&letter("o"), now + PAUSE * 2));
        // ほかの欄に移ったら，すぐに始める
        hold.passed(&letter("k"), now);
        hold.reset();
        assert!(!hold.continues_passing(&letter("y"), now));
    }
}
