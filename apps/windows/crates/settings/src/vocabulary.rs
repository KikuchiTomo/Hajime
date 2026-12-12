#![forbid(unsafe_code)]

//! 追加の語彙(macOS の ExtraVocabularyView)．利用者が選んだ配布物のファイルをエンジンが確認して入れる，同梱の辞書の代わりに使う大きい辞書．
//! 状態は設定のファイルの項目ではないので，「vocabulary.」で始まる道筋の値にして，ページの部品(読むだけの行とボタン)の条件に使う．
//!
//! 入れるときはエンジンが数百 MB のファイルを確認して展開するので，応答は別のスレッドで待ち，待つあいだはボタンを使えなくする

use crate::store::Fields;
use crate::strings::vocabulary;
use ipc::{ExtraVocabularyState, FileFailure};
use serde_json::Value;

/// 今の状態(STATE_… の値．まだ読めていなければ空)
pub const STATE: &str = "vocabulary.state";
pub const STATE_NOT_INSTALLED: &str = "notInstalled";
pub const STATE_IN_USE: &str = "inUse";
pub const STATE_STARTS_NEXT_TIME: &str = "startsNextTime";
pub const STATE_ENDS_NEXT_TIME: &str = "endsNextTime";
pub const STATE_REJECTED: &str = "rejected";
/// エンジンがファイルを確認しているのを待っている
pub const STATE_INSTALLING: &str = "installing";
/// 動いているエンジンが追加の語彙の要求を知らない
pub const STATE_UNSUPPORTED: &str = "unsupported";

/// 状態ごとに画面に出す文
pub const STATES: &[(&str, &str)] = &[
    (STATE_NOT_INSTALLED, vocabulary::NOT_INSTALLED),
    (STATE_IN_USE, vocabulary::IN_USE),
    (STATE_STARTS_NEXT_TIME, vocabulary::STARTS_NEXT_TIME),
    (STATE_ENDS_NEXT_TIME, vocabulary::ENDS_NEXT_TIME),
    (STATE_REJECTED, vocabulary::REJECTED),
    (STATE_INSTALLING, vocabulary::INSTALLING),
];

/// エンジンとのやり取りの様子
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum Activity {
    /// 状態をまだ読めていない
    #[default]
    Unknown,
    Known(ExtraVocabularyState),
    /// 入れる頼みの応答を待っている
    Installing,
    Unsupported,
}

impl Activity {
    fn value(self) -> &'static str {
        match self {
            Activity::Unknown => "",
            Activity::Known(ExtraVocabularyState::NotInstalled) => STATE_NOT_INSTALLED,
            Activity::Known(ExtraVocabularyState::InUse) => STATE_IN_USE,
            Activity::Known(ExtraVocabularyState::StartsNextTime) => STATE_STARTS_NEXT_TIME,
            Activity::Known(ExtraVocabularyState::EndsNextTime) => STATE_ENDS_NEXT_TIME,
            Activity::Known(ExtraVocabularyState::Rejected) => STATE_REJECTED,
            Activity::Installing => STATE_INSTALLING,
            Activity::Unsupported => STATE_UNSUPPORTED,
        }
    }
}

/// 画面の部品が読む値
pub fn values(activity: Activity) -> Fields {
    let mut values = Fields::new();
    values.insert(STATE.into(), Value::String(activity.value().into()));
    values
}

/// 入れられなかったときの知らせ
pub fn failed(reason: FileFailure) -> &'static str {
    match reason {
        FileFailure::NotVocabulary => vocabulary::NOT_VOCABULARY,
        FileFailure::WriteFailed => vocabulary::WRITE_FAILED,
        FileFailure::Busy => crate::strings::windows::VOCABULARY_BUSY,
        _ => vocabulary::UNREADABLE,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn 状態を部品の値にする() {
        assert_eq!(values(Activity::default())[STATE], json!(""));
        assert_eq!(
            values(Activity::Known(ExtraVocabularyState::InUse))[STATE],
            json!(STATE_IN_USE)
        );
        assert_eq!(values(Activity::Installing)[STATE], json!(STATE_INSTALLING));
        assert_eq!(
            values(Activity::Unsupported)[STATE],
            json!(STATE_UNSUPPORTED)
        );
    }

    #[test]
    fn どの状態にも画面に出す文がある() {
        for state in [
            ExtraVocabularyState::NotInstalled,
            ExtraVocabularyState::InUse,
            ExtraVocabularyState::StartsNextTime,
            ExtraVocabularyState::EndsNextTime,
            ExtraVocabularyState::Rejected,
        ] {
            let value = Activity::Known(state).value();
            assert!(STATES.iter().any(|(known, _)| *known == value), "{value}");
        }
    }

    #[test]
    fn 配布物でないファイルは理由を分けて知らせる() {
        assert_eq!(
            failed(FileFailure::NotVocabulary),
            vocabulary::NOT_VOCABULARY
        );
        assert_eq!(failed(FileFailure::NotFound), vocabulary::UNREADABLE);
    }
}
