#![forbid(unsafe_code)]

//! 入力先の情報(Windows)．直近に入力先になったアプリの種類を，ゲームなどの不具合を報告するときに写せる文にする．
//! 実行ファイルの名前・ウィンドウのクラス名・入力欄の状態だけで，入力した文字や候補は含まない(エンジンも持たない)

use crate::strings::windows_targets as targets;
use ipc::TargetEntry;

/// 知らせるウィンドウに出す文．記録が無ければ，その旨を出す
pub fn report(entries: &[TargetEntry]) -> String {
    if entries.is_empty() {
        return targets::EMPTY.to_string();
    }
    let lines: Vec<String> = entries.iter().map(line).collect();
    format!("{}\n\n{}", targets::COPY_HINT, lines.join("\n"))
}

/// 1 つの入力先．「app.exe | GLFW30 | 入力欄あり，キーボード無効 | dynamic=0x0 static=0x4 active=0x2」
fn line(entry: &TargetEntry) -> String {
    let target = &entry.target;
    let mut field = vec![if target.has_context {
        targets::HAS_CONTEXT
    } else {
        targets::NO_CONTEXT
    }];
    if target.keyboard_disabled {
        field.push(targets::KEYBOARD_DISABLED);
    }
    if target.empty_context {
        field.push(targets::EMPTY_CONTEXT);
    }
    if target.exclusive_full_screen == Some(true) {
        field.push(targets::EXCLUSIVE_FULL_SCREEN);
    }
    let flags: Vec<String> = [
        ("dynamic", target.dynamic_flags),
        ("static", target.static_flags),
        ("active", target.active_flags),
    ]
    .into_iter()
    .filter_map(|(name, value)| value.map(|value| format!("{name}={value:#x}")))
    .collect();
    [
        entry
            .application_id
            .clone()
            .unwrap_or_else(|| targets::UNKNOWN.to_string()),
        target
            .window_class
            .clone()
            .unwrap_or_else(|| targets::UNKNOWN.to_string()),
        field.join("，"),
        flags.join(" "),
    ]
    .join(" | ")
}

#[cfg(test)]
mod tests {
    use super::*;
    use ipc::TargetInfo;

    #[test]
    fn 入力先の種類だけを写せる文にする() {
        let entries = [
            TargetEntry {
                application_id: Some("javaw.exe".into()),
                target: TargetInfo {
                    window_class: Some("GLFW30".into()),
                    has_context: true,
                    keyboard_disabled: false,
                    empty_context: false,
                    dynamic_flags: Some(0),
                    static_flags: Some(4),
                    active_flags: Some(2),
                    exclusive_full_screen: Some(true),
                },
            },
            TargetEntry {
                application_id: None,
                target: TargetInfo {
                    window_class: None,
                    has_context: false,
                    keyboard_disabled: true,
                    empty_context: true,
                    dynamic_flags: None,
                    static_flags: None,
                    active_flags: None,
                    exclusive_full_screen: None,
                },
            },
        ];
        let report = report(&entries);
        let lines: Vec<&str> = report.lines().collect();
        assert_eq!(lines[0], targets::COPY_HINT);
        assert_eq!(
            lines[2],
            "javaw.exe | GLFW30 | 入力欄あり，排他のフルスクリーン | dynamic=0x0 static=0x4 active=0x2"
        );
        assert_eq!(
            lines[3],
            "不明 | 不明 | 入力欄なし，キーボード無効，空の入力欄 | "
        );
    }

    #[test]
    fn 記録が無ければその旨を出す() {
        assert_eq!(report(&[]), targets::EMPTY);
    }
}
