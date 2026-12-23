#![forbid(unsafe_code)]

//! 止める・起動するプログラムの名前の決まり

/// 新しい版のエンジンと候補ウィンドウ
pub const ENGINE: [&str; 2] = ["hajime-engine.exe", "hajime-candidates.exe"];

pub fn is_named(name: &str, names: &[&str]) -> bool {
    names.iter().any(|known| known.eq_ignore_ascii_case(name))
}

/// ログオンのときに起動する登録の値("C:\…\hajime-engine.exe" か，引用符の無いもの)から，エンジンの場所を取り出す．
/// エンジンでないもの・引数の付いたもの・場所の書き方の違うものは None(起動しない)
pub fn engine_path(value: &str) -> Option<&str> {
    let value = value.trim();
    let path = match value.strip_prefix('"') {
        Some(rest) => rest.strip_suffix('"')?,
        None => value,
    };
    let (folder, name) = path.rsplit_once('\\')?;
    let is_absolute = folder.as_bytes().get(1..3) == Some(b":\\");
    (is_absolute
        && !path.contains('"')
        && is_named(name, &["hajime-engine.exe", "hajime-engine-host.exe"]))
    .then_some(path)
}

/// 場所からファイルの名前を取り出す
pub fn file_name(path: &str) -> &str {
    path.rsplit_once('\\').map_or(path, |(_, name)| name)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn 登録の値からエンジンの場所を取り出す() {
        let path = r"C:\Program Files\Hajime\app\0.4.20\hajime-engine.exe";
        assert_eq!(engine_path(&format!("\"{path}\"")), Some(path));
        assert_eq!(engine_path(path), Some(path));
        let old = r"C:\Program Files\Hajime\hajime-engine-host.exe";
        assert_eq!(engine_path(&format!("\"{old}\"")), Some(old));
    }

    #[test]
    fn エンジンでないものは起動しない() {
        for value in [
            "",
            "\"\"",
            "hajime-engine.exe",
            r"\\server\share\hajime-engine.exe",
            r"C:\Windows\System32\cmd.exe",
            "\"C:\\Hajime\\hajime-engine.exe\" --stop-running",
            "\"C:\\Hajime\\hajime-engine.exe",
        ] {
            assert_eq!(engine_path(value), None, "{value}");
        }
    }

    #[test]
    fn 名前の大文字と小文字を区別しない() {
        assert!(is_named("Hajime-Engine.EXE", &ENGINE));
        assert!(!is_named("hajime-engine-host.exe", &ENGINE));
    }
}
