#![forbid(unsafe_code)]

//! コマンド hajime-ime の入り口(R-40)．PATH に入れるのは，この実行ファイルだけを置いた インストール先\bin\ にする．
//! 本体(core の hajime-ime)は，それが使う DLL と一緒に，版ごとのフォルダ(インストール先\app\<版>\)にある．そこを PATH に入れると，
//! ほかのプログラムがその DLL を読んでしまい，更新で場所も変わる．.cmd から本体を呼ぶ形は，渡した文字を cmd.exe が命令として読むことがあるので使わない

use std::path::{Path, PathBuf};
use std::process::Command;

const PROGRAM: &str = "hajime-ime.exe";
/// 本体を動かせなかったときの終了コード(core の ControlExitCode.failure と同じ)
const FAILURE: i32 = 1;

/// インストール先\bin\hajime-ime.exe から見た，本体の場所
fn program(entrance: &Path) -> Option<PathBuf> {
    let root = entrance.parent()?.parent()?;
    Some(ipc::installation::version_folder(root).join(PROGRAM))
}

fn main() {
    let status = std::env::current_exe()
        .ok()
        .and_then(|entrance| program(&entrance))
        .and_then(|program| {
            Command::new(program)
                .args(std::env::args_os().skip(1))
                .status()
                .ok()
        });
    let code = match status {
        Some(status) => status.code().unwrap_or(FAILURE),
        None => {
            eprintln!("Hajime IME のコマンドを起動できませんでした．Hajime IME をインストールし直してください．");
            FAILURE
        }
    };
    std::process::exit(code);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn 同じ版のフォルダにある本体を動かす() {
        let root = Path::new("install");
        let expected = root
            .join("app")
            .join(env!("CARGO_PKG_VERSION"))
            .join(PROGRAM);
        assert_eq!(program(&root.join("bin").join(PROGRAM)), Some(expected));
    }

    #[test]
    fn 置き場所の分からない入り口からは動かさない() {
        assert_eq!(program(Path::new("")), None);
    }
}
