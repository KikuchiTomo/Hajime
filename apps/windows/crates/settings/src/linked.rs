#![forbid(unsafe_code)]

//! リンクしたファイル(macOS の LinkedDictionariesView)．利用者が管理する辞書のファイルを，エンジンが読み取り専用で参照する．
//! 一覧と状態は設定のファイルの項目ではないので，「linked.」で始まる道筋の値にして，ほかのページと同じ部品
//! (オン・オフ，読むだけの値，注記)で出す．変えたときは道筋から要求を作ってエンジンに頼む．
//!
//! 追加・オンとオフの切り替え・読み直しは，エンジンがファイルを読み終えるまで応答が返らない．
//! つながらないネットワークドライブなどでは時間がかかるので，ファイルの読み書きと同じ時間だけ別のスレッドで待ち，
//! 待つあいだは一覧の操作を止める(Activity::Reading)

use crate::store::Fields;
use crate::strings::linked;
use ipc::{
    LinkedDictionaryEditFailure, LinkedDictionaryFailure, LinkedDictionaryInfo, RequestBody,
};
use serde_json::Value;

const PREFIX: &str = "linked.";
/// リンクしたファイルが 1 つも無い
pub const EMPTY: &str = "linked.empty";
/// 上限までリンクしていない(ファイルを追加できる)
pub const HAS_ROOM: &str = "linked.hasRoom";
/// 読み直すファイルがある
pub const HAS_FILES: &str = "linked.hasFiles";
/// エンジンとのやり取りの様子(Activity の値．一覧をまだ読めていなければ空)
pub const STATE: &str = "linked.state";
/// 頼みを受けられる(オン・オフと削除を使える)
pub const STATE_READY: &str = "ready";
/// ファイルを読む頼みの応答を待っている
pub const STATE_READING: &str = "reading";
/// 動いているエンジンがリンクしたファイルの要求を知らない
pub const STATE_UNSUPPORTED: &str = "unsupported";

/// エンジンとのやり取りの様子
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum Activity {
    /// 頼みを受けられる
    #[default]
    Ready,
    /// 追加・オンとオフの切り替え・読み直しの応答を待っている．待つあいだは一覧を変えさせない
    Reading,
    /// 動いているエンジンが，リンクしたファイルの要求を知らない前のバージョン．一覧も操作のボタンも出さない
    Unsupported,
}

impl Activity {
    fn value(self) -> &'static str {
        match self {
            Activity::Ready => STATE_READY,
            Activity::Reading => STATE_READING,
            Activity::Unsupported => STATE_UNSUPPORTED,
        }
    }
}

/// 読めなかった理由の値(failure_path の値)と，画面に出す文．リンクできたファイルの状態なので，使えないパスは無い
pub const FAILURES: &[(&str, &str)] = &[
    ("missing", linked::MISSING),
    ("unreadable", linked::UNREADABLE),
    ("tooLarge", linked::TOO_LARGE),
    ("tooManyEntries", linked::TOO_MANY_ENTRIES),
];

/// リンクしたファイルの道筋か
pub fn is_linked_path(path: &str) -> bool {
    path.starts_with(PREFIX)
}

/// index 番目のファイルがあるか
pub fn exists_path(index: usize) -> String {
    format!("{PREFIX}{index}.exists")
}

/// index 番目のファイルを使うか(オン・オフ)
pub fn enabled_path(index: usize) -> String {
    format!("{PREFIX}{index}.enabled")
}

/// index 番目のファイルを読めなかった理由(FAILURES の値．読めていれば空)
pub fn failure_path(index: usize) -> String {
    format!("{PREFIX}{index}.failure")
}

fn failure_value(failure: LinkedDictionaryFailure) -> &'static str {
    match failure {
        LinkedDictionaryFailure::Missing => "missing",
        // 使えないパスはリンクするときに断られるので，読めないファイルとして出す
        LinkedDictionaryFailure::Unreadable | LinkedDictionaryFailure::InvalidPath => "unreadable",
        LinkedDictionaryFailure::TooLarge => "tooLarge",
        LinkedDictionaryFailure::TooManyEntries => "tooManyEntries",
    }
}

/// エンジンがファイルを読んでから答える要求か(追加・オンとオフの切り替え・読み直し)．ファイルの読み書きと同じ時間だけ待つ．
/// オフへの切り替えはファイルを読まないが，エンジンは同じ経路で受ける(ほかのファイルを読んでいるあいだは busy を返す)ので同じに扱う．
/// 一覧を読む・リンクを外す要求は，エンジンがすぐに答える(protocol/README.md)
pub fn reads_file(body: &RequestBody) -> bool {
    matches!(
        body,
        RequestBody::AddLinkedDictionary { .. }
            | RequestBody::ReloadLinkedDictionaries
            | RequestBody::SetLinkedDictionaryEnabled { .. }
    )
}

/// パスをフォルダとファイルの名前に分ける．「/」で始まる Linux のパスは「/」だけで区切り(ファイルの名前に「\」を使える)，
/// Windows のパスは「\」と「/」のどちらでも区切る．ドライブやルートの直下のファイルは，フォルダに区切りを残す(「C:\」「/」)
pub fn split_path(path: &str) -> (&str, &str) {
    let separator = if path.starts_with('/') {
        path.rfind('/')
    } else {
        path.rfind(['\\', '/'])
    };
    let Some(index) = separator else {
        return ("", path);
    };
    // 区切りは ASCII なので，次のバイトは文字の境目
    let name = &path[index + 1..];
    let folder = &path[..index];
    if folder.is_empty() || folder.ends_with(':') {
        (&path[..=index], name)
    } else {
        (folder, name)
    }
}

/// 一覧と状態を，画面の部品が読む値にする．rows は画面に並べた行の数(上限の数)で，ファイルの無い行の値も入れる
pub fn values(
    dictionaries: &[LinkedDictionaryInfo],
    limit: usize,
    rows: usize,
    activity: Activity,
) -> Fields {
    let ready = activity == Activity::Ready;
    let mut values = Fields::new();
    values.insert(STATE.into(), Value::String(activity.value().into()));
    // エンジンが要求を知らないときは一覧を読めていないので，「ファイルはありません」とは出さない
    values.insert(
        EMPTY.into(),
        Value::Bool(activity != Activity::Unsupported && dictionaries.is_empty()),
    );
    values.insert(
        HAS_FILES.into(),
        Value::Bool(ready && !dictionaries.is_empty()),
    );
    values.insert(
        HAS_ROOM.into(),
        Value::Bool(ready && dictionaries.len() < limit),
    );
    for index in 0..rows {
        let dictionary = dictionaries.get(index);
        values.insert(exists_path(index), Value::Bool(dictionary.is_some()));
        values.insert(
            enabled_path(index),
            Value::Bool(dictionary.is_some_and(|dictionary| dictionary.is_enabled)),
        );
        // 無効にしたファイルは読まないので，前に読めなかった理由も出さない
        let failure = dictionary
            .filter(|dictionary| dictionary.is_enabled)
            .and_then(|dictionary| dictionary.failure)
            .map_or("", failure_value);
        values.insert(failure_path(index), Value::String(failure.into()));
    }
    values
}

/// オン・オフを変えた値から要求を作る．リンクしたファイルのオン・オフの道筋でなければ None
pub fn request(
    path: &str,
    value: &Value,
    dictionaries: &[LinkedDictionaryInfo],
) -> Option<RequestBody> {
    let index: usize = path
        .strip_prefix(PREFIX)?
        .strip_suffix(".enabled")?
        .parse()
        .ok()?;
    Some(RequestBody::SetLinkedDictionaryEnabled {
        id: dictionaries.get(index)?.id.clone(),
        enabled: value.as_bool()?,
    })
}

/// 状態の行に出す文(単語の数・読み飛ばした行の数・最後に読んだ時刻)．UIStrings.LinkedDictionaries.summary と同じ形．
/// local_time は UTC の時刻をこの PC の時刻にする(できなければ UTC のまま出す)
pub fn status(
    dictionary: &LinkedDictionaryInfo,
    local_time: impl Fn([u16; 6]) -> Option<[u16; 6]>,
) -> String {
    if !dictionary.is_enabled {
        return linked::DISABLED.to_string();
    }
    let Some(time) = dictionary
        .last_read_at
        .as_deref()
        .and_then(crate::sync::parse_time)
    else {
        return linked::NOT_READ.to_string();
    };
    let time = crate::sync::format_time(local_time(time).unwrap_or(time));
    // 読めなかったときは，読み込んだとは書かず，確認した時刻と使い続けている前回の単語の数を出す
    if dictionary.failure.is_some() {
        return linked::checked(dictionary.entry_count, &time);
    }
    linked::summary(dictionary.entry_count, dictionary.skipped_line_count, &time)
}

/// 一覧を変えられなかったときの知らせ．使えないパスは，Windows のネットワーク上の場所(「\\」で始まるパス)と長すぎるパス
pub fn failed(reason: LinkedDictionaryEditFailure, limit: usize) -> String {
    match reason {
        LinkedDictionaryEditFailure::InvalidPath
        | LinkedDictionaryEditFailure::UnknownDictionary => linked::INVALID_PATH.to_string(),
        LinkedDictionaryEditFailure::AlreadyLinked => linked::ALREADY_LINKED.to_string(),
        LinkedDictionaryEditFailure::TooMany => linked::too_many(limit),
        LinkedDictionaryEditFailure::WriteFailed => {
            crate::strings::settings::SAVE_FAILED.to_string()
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn dictionary(id: &str, path: &str) -> LinkedDictionaryInfo {
        LinkedDictionaryInfo {
            id: id.into(),
            path: path.into(),
            is_enabled: true,
            entry_count: 1200,
            skipped_line_count: 0,
            last_read_at: Some("2026-12-11T03:04:05Z".into()),
            failure: None,
        }
    }

    fn list() -> Vec<LinkedDictionaryInfo> {
        vec![
            dictionary("a", "C:\\Users\\a\\terms.tsv"),
            LinkedDictionaryInfo {
                failure: Some(LinkedDictionaryFailure::Missing),
                entry_count: 0,
                ..dictionary("b", "C:\\Users\\a\\gone.tsv")
            },
            LinkedDictionaryInfo {
                is_enabled: false,
                failure: Some(LinkedDictionaryFailure::TooLarge),
                last_read_at: None,
                ..dictionary("c", "C:\\Users\\a\\off.tsv")
            },
        ]
    }

    #[test]
    fn 一覧を部品の値にする() {
        let values = values(&list(), 4, 4, Activity::Ready);
        assert_eq!(values[STATE], json!(STATE_READY));
        assert_eq!(values[EMPTY], json!(false));
        assert_eq!(values[HAS_FILES], json!(true));
        assert_eq!(values[HAS_ROOM], json!(true));
        assert_eq!(values[&exists_path(0)], json!(true));
        assert_eq!(values[&enabled_path(0)], json!(true));
        assert_eq!(values[&failure_path(0)], json!(""));
        assert_eq!(values[&failure_path(1)], json!("missing"));
        // 無効にしたファイルは，オフにして理由を出さない
        assert_eq!(values[&enabled_path(2)], json!(false));
        assert_eq!(values[&failure_path(2)], json!(""));
        // ファイルの無い行は出さない
        assert_eq!(values[&exists_path(3)], json!(false));
    }

    #[test]
    fn 上限までリンクしたら追加できない() {
        let values = values(&list(), 3, 3, Activity::Ready);
        assert_eq!(values[HAS_ROOM], json!(false));
        let empty = super::values(&[], 4, 4, Activity::Ready);
        assert_eq!(empty[EMPTY], json!(true));
        assert_eq!(empty[HAS_FILES], json!(false));
        assert_eq!(empty[HAS_ROOM], json!(true));
    }

    #[test]
    fn 応答を待っているあいだは追加も読み直しもできない() {
        let values = values(&list(), 4, 4, Activity::Reading);
        assert_eq!(values[STATE], json!(STATE_READING));
        assert_eq!(values[HAS_ROOM], json!(false));
        assert_eq!(values[HAS_FILES], json!(false));
        // 一覧はそのまま出す
        assert_eq!(values[EMPTY], json!(false));
        assert_eq!(values[&exists_path(0)], json!(true));
        assert_eq!(values[&enabled_path(0)], json!(true));
        assert_eq!(values[&failure_path(1)], json!("missing"));
    }

    #[test]
    fn 要求を知らないエンジンでは一覧もファイルが無いことも出さない() {
        let values = values(&[], 0, 4, Activity::Unsupported);
        assert_eq!(values[STATE], json!(STATE_UNSUPPORTED));
        assert_eq!(values[EMPTY], json!(false));
        assert_eq!(values[HAS_ROOM], json!(false));
        assert_eq!(values[HAS_FILES], json!(false));
        assert_eq!(values[&exists_path(0)], json!(false));
    }

    #[test]
    fn ファイルを読んでから答える要求を見分ける() {
        let id = || "a".to_string();
        for body in [
            RequestBody::AddLinkedDictionary {
                path: "C:\\a.tsv".into(),
            },
            RequestBody::ReloadLinkedDictionaries,
            RequestBody::SetLinkedDictionaryEnabled {
                id: id(),
                enabled: true,
            },
            // オフへの切り替えも，エンジンは同じ経路で受ける
            RequestBody::SetLinkedDictionaryEnabled {
                id: id(),
                enabled: false,
            },
        ] {
            assert!(reads_file(&body));
        }
        for body in [
            RequestBody::ReadLinkedDictionaries,
            RequestBody::RemoveLinkedDictionary { id: id() },
            RequestBody::ReadSync,
        ] {
            assert!(!reads_file(&body));
        }
    }

    #[test]
    fn パスをフォルダとファイルの名前に分ける() {
        assert_eq!(
            split_path("C:\\Users\\a\\OneDrive\\ドキュメント\\用語集\\project-terms.tsv"),
            (
                "C:\\Users\\a\\OneDrive\\ドキュメント\\用語集",
                "project-terms.tsv"
            )
        );
        assert_eq!(
            split_path("/home/a/用語集/terms.tsv"),
            ("/home/a/用語集", "terms.tsv")
        );
        // ドライブやルートの直下は，フォルダに区切りを残す
        assert_eq!(split_path("C:\\terms.tsv"), ("C:\\", "terms.tsv"));
        assert_eq!(split_path("/terms.tsv"), ("/", "terms.tsv"));
        // Windows のパスは「/」でも区切る
        assert_eq!(split_path("C:/words/terms.tsv"), ("C:/words", "terms.tsv"));
        // Linux のファイルの名前には「\」を使える
        assert_eq!(split_path("/home/a/b\\c.tsv"), ("/home/a", "b\\c.tsv"));
        // 区切りが無ければ，全体をファイルの名前にする
        assert_eq!(split_path("terms.tsv"), ("", "terms.tsv"));
        assert_eq!(split_path(""), ("", ""));
    }

    #[test]
    fn 読めなかった理由はどれも画面の文がある() {
        for failure in [
            LinkedDictionaryFailure::InvalidPath,
            LinkedDictionaryFailure::Missing,
            LinkedDictionaryFailure::Unreadable,
            LinkedDictionaryFailure::TooLarge,
            LinkedDictionaryFailure::TooManyEntries,
        ] {
            let value = failure_value(failure);
            assert!(FAILURES
                .iter()
                .any(|(name, text)| *name == value && !text.is_empty()));
        }
    }

    #[test]
    fn オンとオフを変えると_id_で頼む() {
        let list = list();
        assert_eq!(
            request(&enabled_path(1), &json!(false), &list),
            Some(RequestBody::SetLinkedDictionaryEnabled {
                id: "b".into(),
                enabled: false
            })
        );
        assert_eq!(request(&enabled_path(7), &json!(false), &list), None);
        assert_eq!(request(&exists_path(0), &json!(false), &list), None);
        assert_eq!(request("sync.enabled", &json!(false), &list), None);
        assert_eq!(request(&enabled_path(0), &json!("on"), &list), None);
    }

    #[test]
    fn 状態の文に単語の数と読んだ時刻を出す() {
        let list = list();
        let jst = |[year, month, day, hour, minute, second]: [u16; 6]| {
            Some([year, month, day, hour + 9, minute, second])
        };
        assert_eq!(
            status(&list[0], jst),
            "1,200 単語・2026/12/11 12:04 に読み込み"
        );
        // この PC の時刻にできなければ UTC のまま出す
        assert_eq!(
            status(&list[0], |_| None),
            "1,200 単語・2026/12/11 03:04 に読み込み"
        );
        let skipped = LinkedDictionaryInfo {
            skipped_line_count: 2,
            ..list[0].clone()
        };
        assert_eq!(
            status(&skipped, jst),
            "1,200 単語・2 行をスキップ・2026/12/11 12:04 に読み込み"
        );
        // 読めなかったファイルは，確認した時刻と，使い続けている前回の単語の数を出す
        assert_eq!(status(&list[1], jst), "2026/12/11 12:04 に確認");
        let kept = LinkedDictionaryInfo {
            failure: Some(LinkedDictionaryFailure::Unreadable),
            ..list[0].clone()
        };
        assert_eq!(
            status(&kept, jst),
            "2026/12/11 12:04 に確認・前回の 1,200 単語を使用中"
        );
        assert_eq!(status(&list[2], jst), linked::DISABLED);
        let unread = LinkedDictionaryInfo {
            last_read_at: None,
            ..list[0].clone()
        };
        assert_eq!(status(&unread, jst), linked::NOT_READ);
    }

    #[test]
    fn 一覧を変えられなかった理由を知らせる() {
        assert_eq!(
            failed(LinkedDictionaryEditFailure::AlreadyLinked, 4),
            linked::ALREADY_LINKED
        );
        assert_eq!(
            failed(LinkedDictionaryEditFailure::TooMany, 4),
            "リンクできるファイルは 4 個までです"
        );
        assert_eq!(
            failed(LinkedDictionaryEditFailure::InvalidPath, 4),
            linked::INVALID_PATH
        );
        // 一覧に無いファイル(ほかで外した)も，リンクできないファイルとして知らせる
        assert_eq!(
            failed(LinkedDictionaryEditFailure::UnknownDictionary, 4),
            linked::INVALID_PATH
        );
        assert_eq!(
            failed(LinkedDictionaryEditFailure::WriteFailed, 4),
            crate::strings::settings::SAVE_FAILED
        );
    }
}
