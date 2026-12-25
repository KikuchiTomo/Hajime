#![forbid(unsafe_code)]

//! 更新の自動の確認(エンジンが `--auto-check-update` で設定の画面を起動する)の，OS に依らない判断．
//! 記録のファイル(確かめようとした時刻と，知らせた版だけ)の読み書き・間隔の判定・知らせるかの判定と，
//! それらを順に行う流れ(`run`)を置く．通信と通知は OS ごとに `Host` で差し替える．
//! 記録にも通信にも，入力した文字・読み・設定・利用者を識別できる情報は出さない

use crate::update::{self, Version};
use serde::{Deserialize, Serialize};
use std::ffi::OsString;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};

/// 記録を置くフォルダ(データのフォルダの下．エンジンの HostPaths.local と同じ)
const FOLDER: [&str; 2] = ["haji.men", "IME"];
/// XDG_DATA_HOME が無いときの，ホームからの場所(XDG Base Directory の既定)
const DEFAULT_DATA: [&str; 2] = [".local", "share"];
/// 記録の大きさの上限．これより大きければ壊れているとみなして読まない
const MAX_BYTES: u64 = 4096;

/// 記録の中身．ほかのことは覚えない
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Record {
    /// 最後に確かめようとした時刻(UNIX 秒．失敗した試みも含む)
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub last_attempt_at: Option<u64>,
    /// 最後に知らせた版
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub notified_version: Option<String>,
}

impl Record {
    /// 読めない・壊れているときは「記録なし」にする
    pub fn parse(bytes: &[u8]) -> Self {
        // 配列([1])も構造体の項目の並びとして読めてしまうので，オブジェクトの形だけを読む
        serde_json::from_slice::<serde_json::Map<String, serde_json::Value>>(bytes)
            .and_then(|object| serde_json::from_value(object.into()))
            .unwrap_or_default()
    }

    pub fn to_bytes(&self) -> Option<Vec<u8>> {
        serde_json::to_vec(self).ok()
    }
}

/// 最後に確かめようとしてから interval 秒が経ったか．記録が無い・時計が戻って記録が未来のときも確かめてよい
pub fn due(record: &Record, now: u64, interval: f64) -> bool {
    match record.last_attempt_at {
        None => true,
        Some(last) if last > now => true,
        Some(last) => (now - last) as f64 >= interval,
    }
}

/// 知らせる版．latest が今の版より新しく，記録の知らせた版と違うときだけ返す
pub fn version_to_announce(latest: Version, current: Version, record: &Record) -> Option<Version> {
    (latest > current && record.notified_version.as_deref() != Some(latest.to_string().as_str()))
        .then_some(latest)
}

/// Windows の記録のフォルダ(%LOCALAPPDATA%\haji.men\IME)
pub fn windows_folder(local_app_data: Option<OsString>) -> Option<PathBuf> {
    let base = local_app_data.filter(|value| !value.is_empty())?;
    Some(
        FOLDER
            .iter()
            .fold(PathBuf::from(base), |path, part| path.join(part)),
    )
}

/// Linux の記録のフォルダ($XDG_DATA_HOME は絶対パスのときだけ使う．無ければ ~/.local/share の下の haji.men/IME)
pub fn linux_folder(xdg_data_home: Option<OsString>, home: Option<OsString>) -> Option<PathBuf> {
    let base = match xdg_data_home {
        // Linux の絶対パス．Path::is_absolute は動かしている OS の決まりで見るので，Windows でのテストでは合わない
        Some(data) if data.to_string_lossy().starts_with('/') => PathBuf::from(data),
        _ => DEFAULT_DATA.iter().fold(
            PathBuf::from(home.filter(|value| !value.is_empty())?),
            |path, part| path.join(part),
        ),
    };
    Some(FOLDER.iter().fold(base, |path, part| path.join(part)))
}

/// フォルダの下の記録のファイル．名前が 1 つのファイル名でなければ使わない
pub fn record_path(folder: &Path, file_name: &str) -> Option<PathBuf> {
    let valid =
        !file_name.is_empty() && Path::new(file_name).file_name() == Some(file_name.as_ref());
    valid.then(|| folder.join(file_name))
}

/// 記録のファイルを読む．無い・大きすぎる・読めないときは None
pub fn read_file(path: &Path) -> Option<Vec<u8>> {
    let file = std::fs::File::open(path).ok()?;
    if file.metadata().ok()?.len() > MAX_BYTES {
        return None;
    }
    let mut bytes = Vec::new();
    file.take(MAX_BYTES).read_to_end(&mut bytes).ok()?;
    Some(bytes)
}

/// 一時ファイルに書いて置き換える(途中で落ちても壊れない)．unix は本人だけが読み書きできる(ファイル 0600・フォルダ 0700)
pub fn write_file(path: &Path, bytes: &[u8]) -> bool {
    let (Some(folder), Some(name)) = (path.parent(), path.file_name()) else {
        return false;
    };
    if create_folder(folder).is_err() {
        return false;
    }
    let mut temporary_name = name.to_os_string();
    temporary_name.push(format!(".{}.tmp", std::process::id()));
    let temporary = folder.join(temporary_name);
    let written = write_private(&temporary, bytes).is_ok();
    if written && std::fs::rename(&temporary, path).is_ok() {
        return true;
    }
    let _ = std::fs::remove_file(&temporary);
    false
}

#[cfg(unix)]
fn create_folder(folder: &Path) -> std::io::Result<()> {
    use std::os::unix::fs::DirBuilderExt;
    std::fs::DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(folder)
}

#[cfg(not(unix))]
fn create_folder(folder: &Path) -> std::io::Result<()> {
    std::fs::create_dir_all(folder)
}

#[cfg(unix)]
fn write_private(path: &Path, bytes: &[u8]) -> std::io::Result<()> {
    use std::os::unix::fs::OpenOptionsExt;
    let mut file = std::fs::OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(true)
        .mode(0o600)
        .open(path)?;
    file.write_all(bytes)?;
    file.sync_all()
}

#[cfg(not(unix))]
fn write_private(path: &Path, bytes: &[u8]) -> std::io::Result<()> {
    let mut file = std::fs::File::create(path)?;
    file.write_all(bytes)?;
    file.sync_all()
}

/// 知らせの結果
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Notified {
    /// 出せなかった
    Failed,
    /// 出したが，選ばれなかった(閉じた・時間切れ)
    Dismissed,
    /// 選ばれた
    Chosen,
}

/// OS ごとの差し替え
pub trait Host {
    /// 今の時刻(UNIX 秒)
    fn now(&self) -> u64;
    /// 記録のファイルの中身
    fn load(&self) -> Option<Vec<u8>>;
    /// 記録を書く
    fn store(&self, bytes: &[u8]) -> bool;
    /// 知らせを出す道具があるか(無ければ記録も書かず，通信もしない)
    fn can_notify(&self) -> bool;
    /// latest.json を取る(GET だけ．上限と待ち時間は呼び出し側が持つ)
    fn fetch(&self) -> Option<Vec<u8>>;
    /// 知らせを出し，選ばれるか時間切れになるまで待つ．出せたら，待つ前に shown を呼ぶ
    fn notify(&self, version: Version, shown: &mut dyn FnMut()) -> Notified;
    /// 知らせが選ばれた．「更新を確認」の画面を開く
    fn open_update(&self);
}

/// 流れの終わり方(テストで確かめる)
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Outcome {
    UnknownCurrentVersion,
    NoNotifier,
    NotDue,
    /// 記録を書けないので，通信しなかった(同じ日に繰り返さないため)
    RecordNotWritten,
    FetchFailed,
    Malformed,
    NothingNew,
    Announced(Notified),
}

/// 自動の確認の流れ．interval は確かめる間隔(秒)，current は今の版
pub fn run(host: &dyn Host, interval: f64, current: &str) -> Outcome {
    let Some(current) = Version::parse(current) else {
        return Outcome::UnknownCurrentVersion;
    };
    if !host.can_notify() {
        return Outcome::NoNotifier;
    }
    let mut record = host
        .load()
        .map_or_else(Record::default, |bytes| Record::parse(&bytes));
    let now = host.now();
    if !due(&record, now, interval) {
        return Outcome::NotDue;
    }
    // 通信の前に書く(失敗しても同じ日に繰り返さない)
    record.last_attempt_at = Some(now);
    if !store(host, &record) {
        return Outcome::RecordNotWritten;
    }
    let Some(body) = host.fetch() else {
        return Outcome::FetchFailed;
    };
    let Some(latest) = update::latest_version(&body) else {
        return Outcome::Malformed;
    };
    let Some(version) = version_to_announce(latest, current, &record) else {
        return Outcome::NothingNew;
    };
    let notified = host.notify(version, &mut || {
        record.notified_version = Some(version.to_string());
        let _ = store(host, &record);
    });
    if notified == Notified::Chosen {
        host.open_update();
    }
    Outcome::Announced(notified)
}

fn store(host: &dyn Host, record: &Record) -> bool {
    record.to_bytes().is_some_and(|bytes| host.store(&bytes))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::cell::{Cell, RefCell};

    fn version(text: &str) -> Version {
        Version::parse(text).unwrap()
    }

    const DAY: f64 = 86400.0;

    #[test]
    fn リリース候補も_1_度だけ知らせ_正式版はもう一度知らせる() {
        let candidate = version("0.5.0-rc1");
        let release = version("0.5.0");
        assert_eq!(
            version_to_announce(candidate, version("0.4.22"), &Record::default()),
            Some(candidate)
        );
        let notified = Record {
            notified_version: Some("0.5.0-rc1".to_string()),
            ..Record::default()
        };
        assert_eq!(
            version_to_announce(candidate, version("0.4.22"), &notified),
            None
        );
        assert_eq!(
            version_to_announce(release, candidate, &notified),
            Some(release)
        );
        assert_eq!(
            version_to_announce(candidate, release, &Record::default()),
            None
        );
    }

    #[test]
    fn 記録を読む_壊れていれば記録なし() {
        let record = Record::parse(br#"{"lastAttemptAt":100,"notifiedVersion":"0.4.5"}"#);
        assert_eq!(record.last_attempt_at, Some(100));
        assert_eq!(record.notified_version.as_deref(), Some("0.4.5"));
        for bad in [
            &b""[..],
            b"x",
            br#"{"lastAttemptAt":"a"}"#,
            br#"{"lastAttemptAt":-1}"#,
            b"[1]",
        ] {
            assert_eq!(Record::parse(bad), Record::default(), "{bad:?}");
        }
        // 片方だけでも読める．知らない項目は捨てる
        let record = Record::parse(br#"{"notifiedVersion":"1.0.0","other":1}"#);
        assert_eq!(record.last_attempt_at, None);
        assert_eq!(record.notified_version.as_deref(), Some("1.0.0"));
    }

    #[test]
    fn 記録の形は_2_つの項目だけ() {
        let record = Record {
            last_attempt_at: Some(5),
            notified_version: Some("0.4.5".into()),
        };
        let value: serde_json::Value = serde_json::from_slice(&record.to_bytes().unwrap()).unwrap();
        assert_eq!(
            value,
            serde_json::json!({"lastAttemptAt": 5, "notifiedVersion": "0.4.5"})
        );
    }

    #[test]
    fn 間隔が経つまで確かめない() {
        let record = |last| Record {
            last_attempt_at: Some(last),
            notified_version: None,
        };
        assert!(due(&Record::default(), 1000, DAY));
        assert!(!due(&record(1000), 1000, DAY));
        assert!(!due(&record(1000), 1000 + 86399, DAY));
        assert!(due(&record(1000), 1000 + 86400, DAY));
        // 時計が戻って記録が未来になっているときは確かめてよい
        assert!(due(&record(5000), 1000, DAY));
    }

    #[test]
    fn 新しく_まだ知らせていない版だけ知らせる() {
        let none = Record::default();
        let told = Record {
            last_attempt_at: None,
            notified_version: Some("0.4.5".into()),
        };
        assert_eq!(
            version_to_announce(version("0.4.5"), version("0.4.4"), &none),
            Some(version("0.4.5"))
        );
        assert_eq!(
            version_to_announce(version("0.4.5"), version("0.4.4"), &told),
            None
        );
        assert_eq!(
            version_to_announce(version("0.4.6"), version("0.4.4"), &told),
            Some(version("0.4.6"))
        );
        assert_eq!(
            version_to_announce(version("0.4.4"), version("0.4.4"), &none),
            None
        );
        assert_eq!(
            version_to_announce(version("0.4.3"), version("0.4.4"), &none),
            None
        );
    }

    #[test]
    fn 記録のフォルダ() {
        assert_eq!(
            windows_folder(Some(r"C:\Users\a\AppData\Local".into())),
            Some(
                PathBuf::from(r"C:\Users\a\AppData\Local")
                    .join("haji.men")
                    .join("IME")
            )
        );
        assert_eq!(windows_folder(Some("".into())), None);
        assert_eq!(windows_folder(None), None);
        let ime = |base: &str| PathBuf::from(base).join("haji.men").join("IME");
        assert_eq!(
            linux_folder(Some("/data".into()), Some("/home/a".into())),
            Some(ime("/data"))
        );
        // 相対の XDG_DATA_HOME は使わない
        assert_eq!(
            linux_folder(Some("data".into()), Some("/home/a".into())),
            Some(ime("/home/a/.local/share"))
        );
        assert_eq!(
            linux_folder(None, Some("/home/a".into())),
            Some(ime("/home/a/.local/share"))
        );
        assert_eq!(linux_folder(None, None), None);
    }

    #[test]
    fn 記録のファイルの名前は_1_つのファイル名だけ() {
        let folder = Path::new("/x");
        assert_eq!(
            record_path(folder, "update-notice.json"),
            Some(PathBuf::from("/x/update-notice.json"))
        );
        for bad in ["", "../a", "a/b", "/a", ".."] {
            assert_eq!(record_path(folder, bad), None, "{bad}");
        }
    }

    #[test]
    fn 一時ファイルから置き換えて書き_読む() {
        let folder =
            std::env::temp_dir().join(format!("hajime-notice-test-{}", std::process::id()));
        let path = folder.join("sub").join("update-notice.json");
        assert!(write_file(&path, b"{\"lastAttemptAt\":1}"));
        assert_eq!(
            read_file(&path).as_deref(),
            Some(&b"{\"lastAttemptAt\":1}"[..])
        );
        assert!(write_file(&path, b"{\"lastAttemptAt\":2}"));
        assert_eq!(
            read_file(&path).as_deref(),
            Some(&b"{\"lastAttemptAt\":2}"[..])
        );
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let mode = std::fs::metadata(&path).unwrap().permissions().mode() & 0o777;
            assert_eq!(mode, 0o600);
        }
        // 一時ファイルは残らない
        assert_eq!(
            std::fs::read_dir(path.parent().unwrap()).unwrap().count(),
            1
        );
        // 大きすぎる記録は読まない
        assert!(write_file(&path, &vec![b' '; MAX_BYTES as usize + 1]));
        assert_eq!(read_file(&path), None);
        assert_eq!(read_file(&folder.join("none.json")), None);
        let _ = std::fs::remove_dir_all(&folder);
    }

    struct Fake {
        now: u64,
        file: RefCell<Option<Vec<u8>>>,
        notifier: bool,
        manifest: Option<Vec<u8>>,
        result: Notified,
        writable: bool,
        fetched: Cell<u32>,
        opened: Cell<u32>,
        writes: Cell<u32>,
    }

    impl Fake {
        fn new(manifest: Option<&str>) -> Self {
            Self {
                now: 200_000,
                file: RefCell::new(None),
                notifier: true,
                manifest: manifest.map(|text| text.as_bytes().to_vec()),
                result: Notified::Dismissed,
                writable: true,
                fetched: Cell::new(0),
                opened: Cell::new(0),
                writes: Cell::new(0),
            }
        }

        fn record(&self) -> Record {
            self.file
                .borrow()
                .as_deref()
                .map(Record::parse)
                .unwrap_or_default()
        }
    }

    impl Host for Fake {
        fn now(&self) -> u64 {
            self.now
        }
        fn load(&self) -> Option<Vec<u8>> {
            self.file.borrow().clone()
        }
        fn store(&self, bytes: &[u8]) -> bool {
            if self.writable {
                self.writes.set(self.writes.get() + 1);
                *self.file.borrow_mut() = Some(bytes.to_vec());
            }
            self.writable
        }
        fn can_notify(&self) -> bool {
            self.notifier
        }
        fn fetch(&self) -> Option<Vec<u8>> {
            self.fetched.set(self.fetched.get() + 1);
            self.manifest.clone()
        }
        fn notify(&self, _: Version, shown: &mut dyn FnMut()) -> Notified {
            if self.result != Notified::Failed {
                shown();
            }
            self.result
        }
        fn open_update(&self) {
            self.opened.set(self.opened.get() + 1);
        }
    }

    const NEWER: &str = r#"{"version":"0.4.5","files":{"macos":"v0.4.5/Hajime-0.4.5.pkg"}}"#;

    #[test]
    fn 新しい版があれば通信の前に試みを書き_知らせて版を書く() {
        let host = Fake::new(Some(NEWER));
        assert_eq!(
            run(&host, DAY, "0.4.4"),
            Outcome::Announced(Notified::Dismissed)
        );
        let record = host.record();
        assert_eq!(record.last_attempt_at, Some(200_000));
        assert_eq!(record.notified_version.as_deref(), Some("0.4.5"));
        assert_eq!(host.opened.get(), 0);
        // 同じ日にはもう確かめず，間隔が過ぎても同じ版は 2 度知らせない
        assert_eq!(run(&host, DAY, "0.4.4"), Outcome::NotDue);
        let later = Fake {
            now: 200_000 + 86400,
            file: RefCell::new(host.file.borrow().clone()),
            ..Fake::new(Some(NEWER))
        };
        assert_eq!(run(&later, DAY, "0.4.4"), Outcome::NothingNew);
        assert_eq!(later.record().last_attempt_at, Some(286_400));
        assert_eq!(later.record().notified_version.as_deref(), Some("0.4.5"));
    }

    #[test]
    fn 選ばれたら更新の画面を開く() {
        let mut host = Fake::new(Some(NEWER));
        host.result = Notified::Chosen;
        assert_eq!(
            run(&host, DAY, "0.4.4"),
            Outcome::Announced(Notified::Chosen)
        );
        assert_eq!(host.opened.get(), 1);
    }

    #[test]
    fn 知らせを出せなければ版を書かない() {
        let mut host = Fake::new(Some(NEWER));
        host.result = Notified::Failed;
        assert_eq!(
            run(&host, DAY, "0.4.4"),
            Outcome::Announced(Notified::Failed)
        );
        assert_eq!(host.record().notified_version, None);
        assert_eq!(host.record().last_attempt_at, Some(200_000));
    }

    #[test]
    fn 通知の道具が無ければ通信も記録もしない() {
        let mut host = Fake::new(Some(NEWER));
        host.notifier = false;
        assert_eq!(run(&host, DAY, "0.4.4"), Outcome::NoNotifier);
        assert_eq!(host.fetched.get(), 0);
        assert_eq!(host.writes.get(), 0);
    }

    #[test]
    fn 通信に失敗しても試みは記録済み() {
        let host = Fake::new(None);
        assert_eq!(run(&host, DAY, "0.4.4"), Outcome::FetchFailed);
        assert_eq!(host.record().last_attempt_at, Some(200_000));
        assert_eq!(run(&host, DAY, "0.4.4"), Outcome::NotDue);
        assert_eq!(host.fetched.get(), 1);
    }

    #[test]
    fn 最新か形が違えば何も知らせない() {
        assert_eq!(
            run(&Fake::new(Some(NEWER)), DAY, "0.4.5"),
            Outcome::NothingNew
        );
        assert_eq!(
            run(&Fake::new(Some("{}")), DAY, "0.4.4"),
            Outcome::Malformed
        );
        assert_eq!(
            run(&Fake::new(Some(NEWER)), DAY, "dev"),
            Outcome::UnknownCurrentVersion
        );
    }

    #[test]
    fn 記録を書けなければ通信しない() {
        let mut host = Fake::new(Some(NEWER));
        host.writable = false;
        assert_eq!(run(&host, DAY, "0.4.4"), Outcome::RecordNotWritten);
        assert_eq!(host.fetched.get(), 0);
    }

    #[test]
    fn 壊れた記録は記録なしとして確かめる() {
        let host = Fake::new(Some(NEWER));
        *host.file.borrow_mut() = Some(b"garbage".to_vec());
        assert_eq!(
            run(&host, DAY, "0.4.4"),
            Outcome::Announced(Notified::Dismissed)
        );
    }
}
