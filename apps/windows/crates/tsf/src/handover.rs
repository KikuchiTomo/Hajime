#![forbid(unsafe_code)]

//! IMM32 のアプリに，エンジンが使わなかったキーを届ける
//!
//! IMM32 のアプリ(WinForms の TextBox など)では，OnTestKeyDown で受け取ると答えた時点で，OS がそのキーを処理済みにする．
//! そのあと OnKeyDown で受け取らないと答えても，アプリにキーは届かない．組み立て中はすべてのキーを受け取ると答える
//! (filter::consumes)ので，確定してからキーをアプリに渡す返事(英字入力の Space や Enter など)では，キーだけが失われる．
//! 文字のキーは確定の文字列に含め，ほかのキーは打鍵を送り直す

use ipc::{EditOperation, Key, KeyInput, ResponseBody};
use std::time::{Duration, Instant};

/// 送り直した打鍵が TSF に届くのを待つ長さ
const RESENT_WINDOW: Duration = Duration::from_millis(500);

/// 送り直した打鍵が届いてから，同じ打鍵をもう一度尋ねられるまでの長さの上限．これより後の同じキーは利用者が打ったもの
/// (離したことを知らせないアプリでも，続けて押した CapsLock などを取り違えないように)
const SAME_STROKE: Duration = Duration::from_millis(50);

/// キーがアプリに入れる文字．Ctrl か Alt を押したキーと，文字を入れないキーは None
pub fn typed_text(input: &KeyInput) -> Option<&str> {
    if input.modifiers.control || input.modifiers.alt {
        return None;
    }
    match &input.key {
        Key::Space => Some(" "),
        Key::Character { text } => Some(text),
        _ => None,
    }
}

/// 確定してからキーをアプリに渡す返事か．キーが文字を入れるもので，確定のあとに組み立て中の文字が残らないときだけ true
/// (文字を確定の文字列の終わりに足しても，順が変わらない)
pub fn can_join_commit(body: &ResponseBody, input: &KeyInput) -> bool {
    let ResponseBody::Edit {
        handled: false,
        operations,
        ..
    } = body
    else {
        return false;
    };
    let Some(commit) = last_commit(operations) else {
        return false;
    };
    typed_text(input).is_some()
        && operations[commit + 1..].iter().all(|operation| {
            !matches!(operation, EditOperation::SetComposition { segments, .. }
                if segments.iter().any(|segment| !segment.text.is_empty()))
        })
}

/// キーの文字を確定の文字列の終わりに足し，キーを受け取った返事にする．足せない返事はそのまま返す
pub fn join_commit(mut body: ResponseBody, input: &KeyInput) -> ResponseBody {
    if !can_join_commit(&body, input) {
        return body;
    }
    if let (
        Some(typed),
        ResponseBody::Edit {
            handled,
            operations,
            ..
        },
    ) = (typed_text(input), &mut body)
    {
        if let Some(EditOperation::Commit { text }) =
            last_commit(operations).and_then(|index| operations.get_mut(index))
        {
            text.push_str(typed);
            *handled = true;
        }
    }
    body
}

fn last_commit(operations: &[EditOperation]) -> Option<usize> {
    operations
        .iter()
        .rposition(|operation| matches!(operation, EditOperation::Commit { .. }))
}

/// 送り直すキーか．モードを変えるキーと変換・無変換は，アプリが使わず，送り直すと OS のモードが動く恐れがあるので送り直さない
pub fn can_resend(key: &Key) -> bool {
    !matches!(
        key,
        Key::Eisu
            | Key::Kana
            | Key::HankakuZenkaku
            | Key::Henkan
            | Key::Muhenkan
            | Key::LeftAlt
            | Key::RightAlt
            | Key::CapsLock
    )
}

/// 送り直した打鍵の覚え．その打鍵は，もうエンジンが使わないと答えたものなので，エンジンに送らずにアプリに渡す
#[derive(Debug, Default)]
pub struct Resent(Option<Stroke>);

#[derive(Debug, Clone, Copy)]
struct Stroke {
    vk: u16,
    sent_at: Instant,
    /// 送り直した打鍵が届いた時刻
    arrived_at: Option<Instant>,
}

impl Resent {
    pub fn record(&mut self, vk: u16, now: Instant) {
        self.0 = Some(Stroke {
            vk,
            sent_at: now,
            arrived_at: None,
        });
    }

    pub fn clear(&mut self) {
        self.0 = None;
    }

    /// 届いた打鍵は，送り直したものか．同じ打鍵で 2 回(OnTestKeyDown と OnKeyDown)尋ねられることがあるので，覚えは消さない．
    /// ほかのキーが届いたら消す(修飾キーは，送り直した打鍵と組み合わせるものなので消さない)
    pub fn matches(&mut self, vk: u16, is_modifier: bool, now: Instant) -> bool {
        if is_modifier {
            return false;
        }
        match &mut self.0 {
            Some(stroke)
                if stroke.vk == vk
                    && now.saturating_duration_since(stroke.sent_at) <= RESENT_WINDOW
                    && stroke
                        .arrived_at
                        .is_none_or(|at| now.saturating_duration_since(at) <= SAME_STROKE) =>
            {
                stroke.arrived_at.get_or_insert(now);
                true
            }
            _ => {
                self.0 = None;
                false
            }
        }
    }

    /// キーを離した．送り直した打鍵が届いたあとなら，次に押す同じキー(Ctrl+A のあとの A など)は利用者が打ったもの．
    /// 届く前なら，離したのは元の打鍵なので覚えておく
    pub fn released(&mut self, vk: u16) {
        if self
            .0
            .is_some_and(|stroke| stroke.arrived_at.is_some() && stroke.vk == vk)
        {
            self.0 = None;
        }
    }
}

/// 確定した文字を持ち続けない文脈か(TS_SS_TRANSITORY)．flags は文脈の静的な旗
pub fn is_transitory(flags: u32) -> bool {
    const TRANSITORY: u32 = 0x4;
    flags & TRANSITORY != 0
}

/// 入力先の文脈が，OS が IMM32 のアプリのために作ったものか．
/// flags は文脈の静的な旗，has_extension は GUID_COMPARTMENT_TRANSITORYEXTENSION_PARENT に文書があるか(EDIT と RichEdit)，
/// is_emulated は OS が IMM32 のアプリの文書に付ける印があるか．
/// Chromium と Windows ターミナルは，TSF のアプリだが同じ TRANSITORY の旗を立てる．あわせて NOHIDDENTEXT を立てるので見分けられる
pub fn is_imm32(flags: u32, has_extension: bool, is_emulated: bool) -> bool {
    const NO_HIDDEN_TEXT: u32 = 0x8;
    is_transitory(flags) && (has_extension || is_emulated || flags & NO_HIDDEN_TEXT == 0)
}

#[cfg(test)]
mod tests {
    use super::*;
    use ipc::{InputMode, Modifiers, SessionState, TextSegment, TextStyle};

    fn press(key: Key) -> KeyInput {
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

    fn reply(handled: bool, operations: Vec<EditOperation>) -> ResponseBody {
        ResponseBody::Edit {
            handled,
            operations,
            state: SessionState {
                mode: InputMode::Japanese,
                is_composing: false,
                consumed_keys: vec![],
                wake_after_milliseconds: None,
                preceding_text_length: None,
                keyboard_layout: None,
                direct_after_keys: None,
                wants_key_releases: None,
                solo_keys: None,
                candidates: None,
                passes_unlisted_keys: None,
                consumes_only_letters: None,
            },
        }
    }

    fn commit(text: &str) -> EditOperation {
        EditOperation::Commit { text: text.into() }
    }

    fn composition(text: &str) -> EditOperation {
        let segments = if text.is_empty() {
            vec![]
        } else {
            vec![TextSegment {
                text: text.into(),
                style: TextStyle::Reading,
                mark: None,
            }]
        };
        EditOperation::SetComposition {
            segments,
            caret: None,
            panel_anchor: None,
            replaced_length: None,
        }
    }

    /// 返事を直したあとの，受け取ったかどうかと確定の文字列
    fn joined(body: ResponseBody, input: &KeyInput) -> (bool, Vec<String>) {
        let ResponseBody::Edit {
            handled,
            operations,
            ..
        } = join_commit(body, input)
        else {
            panic!("edit でない");
        };
        let texts = operations
            .into_iter()
            .filter_map(|operation| match operation {
                EditOperation::Commit { text } => Some(text),
                _ => None,
            })
            .collect();
        (handled, texts)
    }

    #[test]
    fn 確定してから渡す空白は確定の文字列に含める() {
        let body = || reply(false, vec![commit("hello"), composition("")]);
        assert_eq!(
            joined(body(), &press(Key::Space)),
            (true, vec!["hello ".into()])
        );
        let mut shifted = press(Key::Space);
        shifted.modifiers.shift = true;
        assert_eq!(joined(body(), &shifted), (true, vec!["hello ".into()]));
        assert_eq!(
            joined(body(), &press(Key::Character { text: "/".into() })),
            (true, vec!["hello/".into()])
        );
    }

    #[test]
    fn 文字を入れないキーは確定の文字列に含めない() {
        let body = || reply(false, vec![commit("hello"), composition("")]);
        for key in [
            Key::Enter,
            Key::Tab,
            Key::Escape,
            Key::Left,
            Key::Delete,
            Key::Home,
        ] {
            assert_eq!(joined(body(), &press(key)), (false, vec!["hello".into()]));
        }
        for (control, alt) in [(true, false), (false, true)] {
            let mut input = press(Key::Character { text: "a".into() });
            input.modifiers.control = control;
            input.modifiers.alt = alt;
            assert_eq!(joined(body(), &input), (false, vec!["hello".into()]));
        }
    }

    #[test]
    fn 受け取った返事と確定の無い返事には空白を足さない() {
        // 日本語の入力の Space(変換)や，エンジンがもう空白を含めた確定で，空白を二重にしない
        assert_eq!(
            joined(
                reply(true, vec![commit("hello "), composition("")]),
                &press(Key::Space)
            ),
            (true, vec!["hello ".into()])
        );
        assert_eq!(
            joined(reply(false, vec![]), &press(Key::Space)),
            (false, vec![])
        );
        // 確定のあとに組み立て中の文字が残る
        assert_eq!(
            joined(
                reply(false, vec![commit("hello"), composition("w")]),
                &press(Key::Space)
            ),
            (false, vec!["hello".into()])
        );
    }

    #[test]
    fn モードを変えるキーは送り直さない() {
        for key in [Key::Enter, Key::Tab, Key::Left, Key::Function { number: 4 }] {
            assert!(can_resend(&key));
        }
        for key in [Key::HankakuZenkaku, Key::Henkan, Key::Kana, Key::CapsLock] {
            assert!(!can_resend(&key));
        }
    }

    #[test]
    fn 送り直した打鍵だけをエンジンに送らずに渡す() {
        let start = Instant::now();
        let mut resent = Resent::default();
        assert!(!resent.matches(0x0D, false, start));
        resent.record(0x0D, start);
        // OnTestKeyDown と OnKeyDown の 2 回尋ねられても，間に修飾キーが届いても同じ答え
        assert!(resent.matches(0x0D, false, start));
        assert!(!resent.matches(0x10, true, start));
        assert!(resent.matches(0x0D, false, start));
        // ほかのキーのあとの Enter は，利用者が打ったもの
        assert!(!resent.matches(0x5A, false, start));
        assert!(!resent.matches(0x0D, false, start));
        // 元の打鍵を離した知らせでは消さず，送り直した打鍵を離したら消す(Ctrl+A のあとの A を素通りさせない)
        resent.record(0x41, start);
        resent.released(0x41);
        assert!(resent.matches(0x41, false, start));
        resent.released(0x10);
        assert!(resent.matches(0x41, false, start));
        resent.released(0x41);
        assert!(!resent.matches(0x41, false, start));
        // 離したことが伝わらなくても，少しあとの同じキーは利用者が打ったもの(CapsLock を続けて押す)
        let echo = start + Duration::from_millis(300);
        resent.record(0x14, start);
        assert!(resent.matches(0x14, false, echo));
        assert!(resent.matches(0x14, false, echo + Duration::from_millis(5)));
        assert!(!resent.matches(0x14, false, echo + Duration::from_millis(120)));
        // 長く届かなければ忘れる
        resent.record(0x0D, start);
        assert!(!resent.matches(0x0D, false, start + RESENT_WINDOW * 2));
        resent.record(0x0D, start);
        resent.clear();
        assert!(!resent.matches(0x0D, false, start));
    }

    #[test]
    fn imm32_のアプリだけを見分ける() {
        // EDIT・RichEdit と，自分で描く IMM32 のアプリ
        assert!(is_imm32(0x4, true, false));
        assert!(is_imm32(0x4 | 0x8, true, false));
        assert!(is_imm32(0x4 | 0x8, false, true));
        assert!(is_imm32(0x4, false, false));
        // WPF・Word など
        assert!(!is_imm32(0, false, false));
        // Chromium・Windows ターミナル
        assert!(!is_imm32(0x4 | 0x8, false, false));
    }
}
