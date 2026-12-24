#![forbid(unsafe_code)]

//! 利用者ごとの印(初期設定ウィザードを済ませたか，書き方のチップを開いているかなど)と，ウィンドウを二重に開かないための印．
//! Windows はレジストリ(HKCU の Software\haji.men\IME)と名前付きミューテックスで持つ．Linux は，印を
//! `$XDG_STATE_HOME/haji.men/IME/settings-app.state`(無ければ `~/.local/state` の下)の小さいファイルに，
//! 「名前=0 か 1」の行で持つ．エンジンの設定のファイル(`$XDG_CONFIG_HOME`)には書かない(同期の対象にしない)．
//! ファイルとフォルダは本人だけが読み書きできるようにし，書き込みは一時ファイルからの置き換えで行う

use super::os::PCWSTR;
use std::io::Write;
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt};
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::{Path, PathBuf};

const FOLDER: [&str; 2] = ["haji.men", "IME"];
const FILE: &str = "settings-app.state";
/// XDG_STATE_HOME が無いときの，ホームからの場所(XDG Base Directory の既定)
const DEFAULT_STATE: [&str; 2] = [".local", "state"];
/// 読むファイルの大きさの上限．印は数個なので，これより大きければ壊れているとみなして読まない
const MAX_BYTES: u64 = 16 * 1024;
const OWNER_ONLY_FILE: u32 = 0o600;
const OWNER_ONLY_FOLDER: u32 = 0o700;
/// 初期設定ウィザードを済ませた印
const SETUP: &str = "SetupCompleted";
/// 初めて入れたときの番号を，パッケージが書く場所
const INSTALL_ID: &str = "/var/lib/hajime-ime/install-id";

fn state_file() -> Option<PathBuf> {
    let base = match std::env::var_os("XDG_STATE_HOME") {
        // 相対の場所は使わない(XDG の決まり)
        Some(state) if Path::new(&state).is_absolute() => PathBuf::from(state),
        _ => DEFAULT_STATE
            .iter()
            .fold(PathBuf::from(std::env::var_os("HOME")?), |path, part| {
                path.join(part)
            }),
    };
    Some(
        FOLDER
            .iter()
            .fold(base, |path, part| path.join(part))
            .join(FILE),
    )
}

/// 印の名前に使える字(行の区切りと「=」を含めない)
fn valid_name(name: &str) -> bool {
    !name.is_empty()
        && name
            .chars()
            .all(|character| character.is_ascii_alphanumeric() || "._-".contains(character))
}

fn parse(text: &str) -> Vec<(String, bool)> {
    text.lines()
        .filter_map(|line| {
            let (name, value) = line.split_once('=')?;
            valid_name(name).then(|| (name.to_string(), value.trim() == "1"))
        })
        .collect()
}

fn read(path: &Path) -> Vec<(String, bool)> {
    let small = std::fs::metadata(path).is_ok_and(|metadata| metadata.len() <= MAX_BYTES);
    if !small {
        return Vec::new();
    }
    std::fs::read_to_string(path)
        .map(|text| parse(&text))
        .unwrap_or_default()
}

fn flag_in(path: &Path, name: &str) -> bool {
    read(path).iter().any(|(known, on)| known == name && *on)
}

/// path の印 name を on にして書く．途中で落ちても前のファイルが残るよう，一時ファイルに書いてから置き換える
fn set_flag_in(path: &Path, name: &str, on: bool) -> bool {
    if !valid_name(name) {
        return false;
    }
    let Some(folder) = path.parent() else {
        return false;
    };
    if std::fs::DirBuilder::new()
        .recursive(true)
        .mode(OWNER_ONLY_FOLDER)
        .create(folder)
        .is_err()
    {
        return false;
    }
    let mut flags = read(path);
    match flags.iter_mut().find(|(known, _)| known == name) {
        Some(flag) => flag.1 = on,
        None => flags.push((name.to_string(), on)),
    }
    let text: String = flags
        .iter()
        .map(|(name, on)| format!("{name}={}\n", u8::from(*on)))
        .collect();
    let temporary = path.with_extension(format!("{}.tmp", std::process::id()));
    let written = std::fs::OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(true)
        .mode(OWNER_ONLY_FILE)
        .open(&temporary)
        .and_then(|mut file| {
            file.write_all(text.as_bytes())?;
            file.sync_all()
        })
        .and_then(|()| std::fs::rename(&temporary, path));
    if written.is_err() {
        let _ = std::fs::remove_file(&temporary);
    }
    written.is_ok()
}

/// 初めて入れたときにパッケージが書いた番号(apps/linux/packaging)．削除で消え，更新では変わらない．無ければ None
fn install_id() -> Option<String> {
    let path = Path::new(INSTALL_ID);
    let small = std::fs::metadata(path).is_ok_and(|metadata| metadata.len() <= MAX_BYTES);
    small.then(|| std::fs::read_to_string(path).ok()).flatten()
}

/// 済ませた印の，この入れ方での名前(削除して入れ直すと変わる．crate::install_mark)
fn setup_name() -> String {
    crate::install_mark::name_for(SETUP, install_id().as_deref())
}

/// 初期設定ウィザードを済ませたか
pub fn setup_completed() -> bool {
    user_switch(&setup_name())
}

/// 今までに一度でも，初期設定ウィザードを済ませたか(入れ直した人には，今のキー設定を残して見せる)
pub fn setup_completed_before() -> bool {
    user_switch(SETUP)
}

/// 初期設定ウィザードを済ませたことを書く
pub fn set_setup_completed() -> bool {
    state_file().is_some_and(|path| {
        set_flag_in(&path, SETUP, true) && set_flag_in(&path, &setup_name(), true)
    })
}

/// Windows は，ログオンのたびの起動で利用者の入力方式に Hajime IME を一度だけ加える．
/// Linux の入力メソッドの一覧は Fcitx 5 が持ち，動いているあいだは Fcitx 5 が自分の設定のファイルを書き戻すので，
/// 外から書き換えない．加え方は初期設定ウィザードの「基本の設定の完了」のページで案内する(design/onboarding/pages.json)
pub fn add_input_method_once() {}

/// この利用者の画面の状態(書き方のチップを開いているかなど)．無ければ false
pub fn user_switch(name: &str) -> bool {
    state_file().is_some_and(|path| flag_in(&path, name))
}

/// この利用者の画面の状態を書く(user_switch)
pub fn set_user_switch(name: &str, on: bool) {
    if let Some(path) = state_file() {
        set_flag_in(&path, name, on);
    }
}

/// 設定の画面が 1 つだけ動くための印の名前(Windows の名前付きミューテックスに当たる)
pub const SETTINGS_INSTANCE: PCWSTR = PCWSTR("hajime.settings");
/// 初期設定ウィザードが 1 つだけ動くための印の名前
pub const SETUP_INSTANCE: PCWSTR = PCWSTR("hajime.setup");

/// name の印を取り，この利用者で動くのがこのプロセスだけになるようにする(二重に開かない)．取れれば true，
/// すでにほかのプロセスが動いていれば false．作れなかったときは，開けなくならないよう true を返す．
/// 印は，エンジンのソケットと同じフォルダ(`$XDG_RUNTIME_DIR/haji.men`．本人だけが読み書きできる)に作るソケット
/// (候補ウィンドウが 1 つだけ動くための印と同じ作り)．あとから起動したプロセスがつなぐと，このプロセスがウィンドウを前に出す
pub fn claim_instance(name: PCWSTR) -> bool {
    let Ok(path) = ipc::unix::socket_path(name.0) else {
        return true;
    };
    if let Some(folder) = path.parent() {
        // フォルダはふだんエンジンが作る．エンジンより先に開いたときのために，同じ権限で作っておく
        let _ = std::fs::DirBuilder::new()
            .recursive(true)
            .mode(OWNER_ONLY_FOLDER)
            .create(folder);
    }
    let listener = match UnixListener::bind(&path) {
        Ok(listener) => listener,
        Err(_) => {
            // つながれば，ほかのプロセスが動いている．つながらなければ前のプロセスが残したソケットなので，消して作り直す
            if UnixStream::connect(&path).is_ok() {
                return false;
            }
            let _ = std::fs::remove_file(&path);
            match UnixListener::bind(&path) {
                Ok(listener) => listener,
                Err(_) => return true,
            }
        }
    };
    // つながれたら，ウィンドウを前に出す(UI のスレッドで)．スレッドはプロセスが終わるまで待ち続ける
    let _ = std::thread::Builder::new()
        .name("settings-instance".into())
        .spawn(move || {
            for connection in listener.incoming() {
                if connection.is_ok() {
                    super::win32::raise_main_window_later();
                }
            }
        });
    true
}

/// すでに動いているプロセスに，ウィンドウを前に出すよう頼む(印のソケットにつなぐ)．頼めたら true．
/// 動いているプロセスがウィンドウを作る前につないでも，そのプロセスが見せるときに前に出る
pub fn activate_existing(name: PCWSTR, _class: PCWSTR) -> bool {
    ipc::unix::socket_path(name.0).is_ok_and(|path| UnixStream::connect(path).is_ok())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::PermissionsExt;

    fn scratch(name: &str) -> PathBuf {
        let folder = std::env::temp_dir().join(format!(
            "hajime-settings-state-{}-{name}",
            std::process::id()
        ));
        let _ = std::fs::remove_dir_all(&folder);
        folder
    }

    #[test]
    fn 印を書いて読み戻し_本人だけが読み書きできるようにする() {
        let folder = scratch("flags");
        let path = folder.join("IME").join(FILE);
        assert!(!flag_in(&path, SETUP));
        assert!(set_flag_in(&path, SETUP, true));
        assert!(set_flag_in(&path, "page.templates", true));
        assert!(set_flag_in(&path, "page.templates", false));
        assert!(flag_in(&path, SETUP));
        assert!(!flag_in(&path, "page.templates"));
        let mode = |path: &Path| std::fs::metadata(path).unwrap().permissions().mode() & 0o777;
        assert_eq!(mode(&path), OWNER_ONLY_FILE);
        assert_eq!(mode(path.parent().unwrap()), OWNER_ONLY_FOLDER);
        let _ = std::fs::remove_dir_all(&folder);
    }

    #[test]
    fn 行を壊す名前は書かず_壊れた行は読み飛ばす() {
        let folder = scratch("names");
        let path = folder.join(FILE);
        assert!(!set_flag_in(&path, "a=b", true));
        assert!(!set_flag_in(&path, "a\nb", true));
        assert!(!set_flag_in(&path, "", true));
        assert_eq!(
            parse("SetupCompleted=1\n壊れた行\n=1\nother=0\n"),
            vec![
                ("SetupCompleted".to_string(), true),
                ("other".to_string(), false)
            ]
        );
        let _ = std::fs::remove_dir_all(&folder);
    }
}
