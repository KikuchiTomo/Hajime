//! 組み立ての途中でエンジンが入れ替わったとき(更新，異常終了)に，新しいエンジンへ初めから打ち直すキー．Windows と Linux で同じ決まりにする．
//!
//! 打ち直すのは，読みだけを見せているあいだ．変換した文字を見せたあとは，打ち直しても同じ文字になるとは限らないので，見えていた文字を確定する．
//! 画面にも OS にも触らず，覚えるキーの型 K は使う側が決める(Linux は入力欄のようすも一緒に覚える)

use ipc::{EditOperation, TextStyle};

/// 覚えておくキーの数の上限．読みだけのまま，これより長く続く組み立ては打ち直さない
pub const MAXIMUM_REPLAYED_KEYS: usize = 256;

/// 今の組み立てで，エンジンが使ったキー．返事の届いていないキーは入れない(使う側が，返事を待つ要求と一緒に持つ)
#[derive(Debug)]
pub struct Typed<K> {
    /// None なら，この組み立てが終わるまで打ち直さない
    keys: Option<Vec<K>>,
}

impl<K> Default for Typed<K> {
    fn default() -> Self {
        Self {
            keys: Some(Vec::new()),
        }
    }
}

/// エンジンの返事のうち，打ち直せるかを決めるもの
pub struct Answer<'a> {
    pub handled: bool,
    /// 返事のあとも組み立て中か
    pub is_composing: bool,
    pub operations: &'a [EditOperation],
    /// パスワードなどの秘密の欄か
    pub is_secure: bool,
}

impl<K> Typed<K> {
    /// 返事が届いた．key は，キーの要求への返事なら，そのキー(時間が経った確認などの返事なら None)
    pub fn answered(&mut self, key: Option<K>, answer: &Answer) {
        if !answer.is_composing {
            self.forget();
            return;
        }
        if answer.is_secure || !answer.operations.iter().all(keeps_reading) {
            self.refuse();
            return;
        }
        let (Some(keys), Some(key)) = (&mut self.keys, key.filter(|_| answer.handled)) else {
            return;
        };
        if keys.len() == MAXIMUM_REPLAYED_KEYS {
            self.refuse();
        } else {
            keys.push(key);
        }
    }

    /// 組み立てが終わった(確定・取り消し・アプリが終わらせた・入力先から外れた)
    pub fn forget(&mut self) {
        self.keys = Some(Vec::new());
    }

    /// キーを打ち直すだけでは同じ組み立てにならないことをした(キーを離した知らせ・モードの切り替え・再変換など)．この組み立ては打ち直さない
    pub fn refuse(&mut self) {
        self.keys = None;
    }

    /// エンジンが落ちた．打ち直すキーを，打った順に取り出す．空なら打ち直さず，見えていた文字を確定する
    pub fn take(&mut self) -> Vec<K> {
        self.keys.replace(Vec::new()).unwrap_or_default()
    }
}

/// 見せているのが，この組み立てで打った読みだけのままか．途中まで確定したあとと，入力位置の前の文字を置き換えたあとは，打ったキーだけでは作り直せない
fn keeps_reading(operation: &EditOperation) -> bool {
    match operation {
        EditOperation::SetComposition {
            segments,
            replaced_length,
            ..
        } => {
            replaced_length.unwrap_or(0) == 0
                && segments
                    .iter()
                    .all(|segment| segment.style == TextStyle::Reading)
        }
        EditOperation::Commit { .. } => false,
        _ => true,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use ipc::TextSegment;

    fn shows(text: &str, style: TextStyle) -> EditOperation {
        EditOperation::SetComposition {
            segments: vec![TextSegment {
                text: text.into(),
                style,
                mark: None,
            }],
            caret: None,
            panel_anchor: None,
            replaced_length: None,
        }
    }

    fn answer(operations: &[EditOperation]) -> Answer<'_> {
        Answer {
            handled: true,
            is_composing: true,
            operations,
            is_secure: false,
        }
    }

    /// 「ky」まで打ち，読みだけを見せている
    fn typed() -> Typed<char> {
        let mut typed = Typed::default();
        for key in ['k', 'y'] {
            typed.answered(Some(key), &answer(&[shows("ky", TextStyle::Reading)]));
        }
        typed
    }

    #[test]
    fn 読みだけを見せているあいだのキーを_打った順に返し_組み立てが終わったら忘れる() {
        let mut keys = typed();
        // 時間が経った確認の返事と，エンジンが使わなかったキーは数えない
        keys.answered(None, &answer(&[]));
        let unused = Answer {
            handled: false,
            ..answer(&[])
        };
        keys.answered(Some('x'), &unused);
        assert_eq!(keys.take(), ['k', 'y']);
        assert!(keys.take().is_empty());

        let mut keys = typed();
        let ended = Answer {
            is_composing: false,
            ..answer(&[])
        };
        keys.answered(Some('\n'), &ended);
        assert!(keys.take().is_empty());
        let mut keys = typed();
        keys.forget();
        assert!(keys.take().is_empty());
    }

    #[test]
    fn 変換した文字を見せたか途中まで確定したら_その組み立ては打ち直さない() {
        let commit = EditOperation::Commit { text: "今".into() };
        let reading = shows("ky", TextStyle::Reading);
        for operations in [
            vec![shows("今日", TextStyle::Converted)],
            vec![shows("今日", TextStyle::Focused)],
            vec![commit, reading.clone()],
        ] {
            let mut keys = typed();
            keys.answered(Some('o'), &answer(&operations));
            // 読みに戻っても，打ち直さない
            keys.answered(Some('u'), &answer(std::slice::from_ref(&reading)));
            assert!(keys.take().is_empty(), "{operations:?}");
        }
        // 次の組み立ては打ち直せる
        let mut keys = typed();
        keys.refuse();
        keys.forget();
        keys.answered(Some('a'), &answer(&[reading]));
        assert_eq!(keys.take(), ['a']);
    }

    #[test]
    fn 秘密の欄と_長すぎる組み立ては打ち直さない() {
        let mut keys = typed();
        let secure = Answer {
            is_secure: true,
            ..answer(&[])
        };
        keys.answered(Some('o'), &secure);
        assert!(keys.take().is_empty());

        let mut keys = Typed::default();
        for _ in 0..MAXIMUM_REPLAYED_KEYS {
            keys.answered(Some('a'), &answer(&[]));
        }
        keys.answered(Some('a'), &answer(&[]));
        assert!(keys.take().is_empty());
    }
}
