#![forbid(unsafe_code)]

//! 配布物の中の，エンジン・候補ウィンドウ・書体の場所(core の InstallationLayout と同じ決まり)．
//! Windows では，更新のあいだも古いエンジンが動き続けられるよう，版ごとのフォルダ(インストール先\app\<版>\)に置く．
//! 設定の画面だけはインストール先の直下にあるので，自分と同じ版のフォルダを見る．Linux の配布物では，すべて同じ場所にある

use std::path::{Path, PathBuf};

const APPLICATION_FOLDER: &str = "app";

/// この実行ファイルと同じ版の，エンジンなどのあるフォルダ
pub fn program_folder() -> Option<PathBuf> {
    let executable = std::env::current_exe().ok()?;
    let folder = executable.parent()?;
    Some(resolve(folder, env!("CARGO_PKG_VERSION"), |path| {
        path.is_dir()
    }))
}

/// インストール先(root)の中の，この実行ファイルと同じ版のフォルダ
pub fn version_folder(root: &Path) -> PathBuf {
    versioned(root, env!("CARGO_PKG_VERSION"))
}

fn versioned(root: &Path, version: &str) -> PathBuf {
    root.join(APPLICATION_FOLDER).join(version)
}

fn resolve(folder: &Path, version: &str, exists: impl Fn(&Path) -> bool) -> PathBuf {
    let versioned = versioned(folder, version);
    if exists(&versioned) {
        versioned
    } else {
        folder.to_path_buf()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn 設定の画面からは同じ版のフォルダを見る() {
        let root = Path::new("install");
        let versioned = root.join("app").join("0.5.0");
        assert_eq!(resolve(root, "0.5.0", |path| path == versioned), versioned);
    }

    #[test]
    fn 版ごとのフォルダが無ければ同じ場所を見る() {
        let folder = Path::new("install").join("app").join("0.5.0");
        assert_eq!(resolve(&folder, "0.5.0", |_| false), folder);
    }
}
