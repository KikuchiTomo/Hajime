//! DLL の置き場所からインストール先のフォルダを求める．
//!
//! DLL はバージョンごとのフォルダ(インストール先\tsf\<バージョン>\hajime_tsf.dll，32 ビットは …\x86\hajime_tsf.dll)に置く
//! (apps/windows/installer/hajime.wxs)．上書きで入れても，動いているアプリが読み込んだ古い DLL と場所が重ならないので，
//! 再起動を待たずに新しい DLL を登録できる．前のバージョンはインストール先の直下(と x86\)に置いていた

use std::path::{Path, PathBuf};

/// バージョンごとの DLL のフォルダを置くフォルダ(インストール先の下)
pub const TSF_FOLDER: &str = "tsf";
/// 32 ビットの DLL を置くフォルダ
pub const X86_FOLDER: &str = "x86";

/// 前の版の消せない DLL を，再起動で消えるまで退けておくフォルダ(tsf の下)．バージョンの名前と重ならないよう . で始める
pub const RETIRED_FOLDER: &str = ".old";

/// 上書きのあいだ，前の版の DLL を，フォルダの形のまま移しておくフォルダ(tsf の下)．失敗したら元の場所へ戻し，入れ終えたら消す
pub const ASIDE_FOLDER: &str = ".aside";

/// 退けるファイルの名前(元の名前に，重ならないための番号を付ける)
pub fn retired_name(name: &str, process: u32, stamp: u128, attempt: u32) -> String {
    format!("{process}-{stamp}-{attempt}-{name}")
}

/// module(読み込まれた DLL のパス)からインストール先のフォルダを求める
pub fn installation_folder(module: &Path) -> Option<PathBuf> {
    let mut folder = module.parent()?;
    if is_named(folder, X86_FOLDER) {
        folder = folder.parent()?;
    }
    // tsf\<バージョン>\ に置いた DLL なら，tsf の 1 つ上がインストール先
    if let Some(parent) = folder
        .parent()
        .filter(|parent| is_named(parent, TSF_FOLDER))
    {
        folder = parent.parent()?;
    }
    Some(folder.to_path_buf())
}

/// module(読み込まれた DLL のパス)が tsf\<バージョン>\ に置いたものなら，tsf のフォルダとそのバージョンのフォルダの名前
pub fn version_folder(module: &Path) -> Option<(PathBuf, String)> {
    let mut folder = module.parent()?;
    if is_named(folder, X86_FOLDER) {
        folder = folder.parent()?;
    }
    let tsf = folder
        .parent()
        .filter(|parent| is_named(parent, TSF_FOLDER))?;
    let name = folder.file_name()?.to_str()?.to_string();
    Some((tsf.to_path_buf(), name))
}

/// tsf のフォルダの中の names のうち，今のバージョン(current)でないもの(前の版の DLL を置いたフォルダ)
pub fn stale_versions<'a>(names: &'a [String], current: &str) -> Vec<&'a str> {
    names
        .iter()
        .map(String::as_str)
        .filter(|name| !name.eq_ignore_ascii_case(current))
        .filter(|name| !name.is_empty() && *name != "." && *name != "..")
        .collect()
}

/// names のうち，上書きのあいだ移しておくもの(前の版のフォルダ．退けるためのフォルダは除く)
pub fn versions_to_set_aside<'a>(names: &'a [String], current: &str) -> Vec<&'a str> {
    stale_versions(names, current)
        .into_iter()
        .filter(|name| ![RETIRED_FOLDER, ASIDE_FOLDER].contains(name))
        .collect()
}

/// from の中のファイルを，フォルダの形のまま to へ移し，空になったフォルダを消す．読み込まれている DLL も，同じドライブの中なら移せる．
/// フォルダごとは，中の DLL が読み込まれていると移せないので，ファイルを 1 つずつ移す．移せないファイルはその場に残す．
/// to に同じ名前のファイルがあれば置き換え，置き換えられなければ(読み込まれている)その場に残す
pub fn move_tree(from: &Path, to: &Path) {
    let Ok(entries) = std::fs::read_dir(from) else {
        return;
    };
    if std::fs::create_dir_all(to).is_err() {
        return;
    }
    for entry in entries.filter_map(|entry| entry.ok()) {
        let target = to.join(entry.file_name());
        // リンクはたどらない
        if entry.file_type().is_ok_and(|kind| kind.is_dir()) {
            move_tree(&entry.path(), &target);
        } else {
            let _ = std::fs::rename(entry.path(), target);
        }
    }
    let _ = std::fs::remove_dir(from);
}

fn is_named(folder: &Path, name: &str) -> bool {
    folder
        .file_name()
        .and_then(|folder| folder.to_str())
        .is_some_and(|folder| folder.eq_ignore_ascii_case(name))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn バージョンごとのフォルダを_dll_の場所から求める() {
        let module = path(&[
            "C:",
            "Program Files",
            "Hajime",
            "tsf",
            "0.3.4",
            "hajime_tsf.dll",
        ]);
        let tsf = path(&["C:", "Program Files", "Hajime", "tsf"]);
        assert_eq!(
            version_folder(&module),
            Some((tsf.clone(), "0.3.4".to_string()))
        );
        let module = path(&[
            "C:",
            "Program Files",
            "Hajime",
            "tsf",
            "0.3.4",
            "x86",
            "hajime_tsf.dll",
        ]);
        assert_eq!(version_folder(&module), Some((tsf, "0.3.4".to_string())));
        // tsf の下でなければ(前の置き方)何も消さない
        let module = path(&["C:", "Program Files", "Hajime", "hajime_tsf.dll"]);
        assert_eq!(version_folder(&module), None);
    }

    #[test]
    fn 今のバージョンでないフォルダだけを選ぶ() {
        let names = vec![
            "0.3.3".to_string(),
            "0.3.4".to_string(),
            "0.2.7".to_string(),
        ];
        assert_eq!(stale_versions(&names, "0.3.4"), vec!["0.3.3", "0.2.7"]);
        assert!(stale_versions(&["0.3.4".to_string()], "0.3.4").is_empty());
        // 退けたファイルのフォルダも今の版ではないので選ぶ(再起動を待つ)
        assert_eq!(
            stale_versions(&[RETIRED_FOLDER.to_string(), "0.3.4".to_string()], "0.3.4"),
            vec![RETIRED_FOLDER]
        );
    }

    #[test]
    fn 移しておくのは前の版のフォルダだけ() {
        let names = [RETIRED_FOLDER, ASIDE_FOLDER, "0.4.4", "0.5.0"].map(str::to_string);
        assert_eq!(versions_to_set_aside(&names, "0.5.0"), vec!["0.4.4"]);
        // 入れ終えたら，移しておいたものも消す
        assert_eq!(
            stale_versions(&names, "0.5.0"),
            vec![RETIRED_FOLDER, ASIDE_FOLDER, "0.4.4"]
        );
    }

    #[test]
    fn 前の版の_dll_を移して元に戻せる() {
        let root =
            std::env::temp_dir().join(format!("hajime-tsf-move-tree-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&root);
        let (version, aside) = (root.join("0.4.4"), root.join(ASIDE_FOLDER).join("0.4.4"));
        std::fs::create_dir_all(version.join(X86_FOLDER)).unwrap();
        std::fs::write(version.join("hajime_tsf.dll"), "64").unwrap();
        std::fs::write(version.join(X86_FOLDER).join("hajime_tsf.dll"), "32").unwrap();
        move_tree(&version, &aside);
        assert!(!version.exists());
        assert!(aside.join(X86_FOLDER).join("hajime_tsf.dll").exists());
        move_tree(&root.join(ASIDE_FOLDER), &root);
        assert!(!root.join(ASIDE_FOLDER).exists());
        assert_eq!(
            std::fs::read(version.join("hajime_tsf.dll")).unwrap(),
            b"64"
        );
        assert_eq!(
            std::fs::read(version.join(X86_FOLDER).join("hajime_tsf.dll")).unwrap(),
            b"32"
        );
        std::fs::remove_dir_all(&root).unwrap();
    }

    #[test]
    fn 退けるファイルの名前は試すたびに変わる() {
        let first = retired_name("hajime_tsf.dll", 10, 20, 0);
        assert_eq!(first, "10-20-0-hajime_tsf.dll");
        assert_ne!(first, retired_name("hajime_tsf.dll", 10, 20, 1));
    }

    fn path(parts: &[&str]) -> PathBuf {
        parts.iter().collect()
    }

    #[test]
    fn バージョンごとのフォルダの_dll_からインストール先を求める() {
        let root = path(&["C:", "Program Files", "Hajime"]);
        let module = path(&[
            "C:",
            "Program Files",
            "Hajime",
            "tsf",
            "0.2.7",
            "hajime_tsf.dll",
        ]);
        assert_eq!(installation_folder(&module), Some(root.clone()));
        let module = path(&[
            "C:",
            "Program Files",
            "Hajime",
            "TSF",
            "0.2.7",
            "X86",
            "hajime_tsf.dll",
        ]);
        assert_eq!(installation_folder(&module), Some(root));
    }

    #[test]
    fn 前のバージョンの置き場所でもインストール先を求める() {
        let root = path(&["C:", "Program Files", "Hajime"]);
        let module = path(&["C:", "Program Files", "Hajime", "hajime_tsf.dll"]);
        assert_eq!(installation_folder(&module), Some(root.clone()));
        let module = path(&["C:", "Program Files", "Hajime", "x86", "hajime_tsf.dll"]);
        assert_eq!(installation_folder(&module), Some(root));
    }
}
