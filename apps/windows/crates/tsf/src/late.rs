#![forbid(unsafe_code)]

//! エンジンの返事が間に合わなかったキーの扱い．返事は送った順に反映する(あとのキーの返事を先に反映すると，
//! 確定した文が組み立て中に戻るなど，表示の順が入れ替わる)．返事の前に接続が切れても，打った文字を失わない

use crate::hold::{is_letter, typed};
use ipc::KeyInput;

/// 返事の届いていない要求．P は返事の受け取り口，T は入力欄，S は打鍵
pub struct Late<P, T, S> {
    pub pending: P,
    /// 要求を送ったときの入力欄．返事が届く前にほかの欄へ移っても，元の欄に反映する
    pub target: Option<T>,
    /// キーの要求なら，そのキー
    pub key: Option<KeyInput>,
    /// そのキーの打鍵．エンジンが使わなかったら，アプリに送り直す
    pub stroke: Option<S>,
    /// エンジンが使わなければアプリに渡すキーか．返事が届くまで，あとのキーを溜めている(moving)
    pub moves: bool,
    /// moves のキーを，使われなかったときに送り直してよいか
    pub resends: bool,
    /// 返事の前に接続が切れて，送り直したキーか
    pub is_retry: bool,
}

/// 返事の前に接続が切れたキーを，どうするか
#[derive(Debug, PartialEq)]
pub enum Unanswered {
    /// 新しい接続に，打った順に送り直す
    Send(Vec<KeyInput>),
    /// 送り直しても答えが無かった．同じキーでエンジンが止まり続けないように，打ったままの文字を入れる
    Type(String),
}

/// committed は，画面に出ていた組み立て中の文字を，つなぎ直すときに確定したか．確定したなら，
/// 次の文字までのキー(Enter・Space など)は，その文字に向けて打ったものなので送らない(アプリに余分な改行や空白を入れない)
pub fn unanswered<P, T, S>(late: Vec<Late<P, T, S>>, committed: bool) -> Unanswered {
    let retried = late.iter().any(|late| late.is_retry);
    let keys = late
        .into_iter()
        .filter_map(|late| late.key)
        .skip_while(|key| committed && !is_letter(key));
    if retried {
        Unanswered::Type(typed(&keys.collect::<Vec<_>>()))
    } else {
        Unanswered::Send(keys.collect())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use ipc::{Key, Modifiers};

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

    fn letters(text: &str) -> Vec<KeyInput> {
        text.chars()
            .map(|letter| {
                key(Key::Character {
                    text: letter.to_string(),
                })
            })
            .collect()
    }

    fn late(keys: Vec<KeyInput>, is_retry: bool) -> Vec<Late<(), (), ()>> {
        keys.into_iter()
            .map(|key| Late {
                pending: (),
                target: None,
                stroke: None,
                moves: false,
                resends: false,
                key: Some(key),
                is_retry,
            })
            .collect()
    }

    #[test]
    fn 返事の無いキーは打った順に全部送り直す() {
        let mut keys = letters("uha");
        keys.push(key(Key::Enter));
        keys.extend(letters("a"));
        assert_eq!(
            unanswered(late(keys.clone(), false), true),
            Unanswered::Send(keys)
        );
    }

    #[test]
    fn 確定した文字に向けて打った_enter_は送らない() {
        let keys = vec![key(Key::Space), key(Key::Enter)];
        assert_eq!(
            unanswered(late(keys.clone(), false), true),
            Unanswered::Send(vec![])
        );
        assert_eq!(
            unanswered(late(keys.clone(), false), false),
            Unanswered::Send(keys)
        );
    }

    #[test]
    fn 送り直しても答えが無ければ打ったままの文字を入れる() {
        let mut keys = letters("kax");
        keys.push(key(Key::Backspace));
        keys.push(key(Key::Enter));
        assert_eq!(
            unanswered(late(keys, true), true),
            Unanswered::Type("ka".into())
        );
    }

    #[test]
    fn キーでない要求は送り直さない() {
        let request: Late<(), (), ()> = Late {
            pending: (),
            target: None,
            stroke: None,
            moves: false,
            resends: false,
            key: None,
            is_retry: false,
        };
        assert_eq!(unanswered(vec![request], false), Unanswered::Send(vec![]));
    }
}
