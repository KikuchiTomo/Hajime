#![forbid(unsafe_code)]

//! 更新の自動の確認(`--auto-check-update`)．エンジンが，設定がオンのときだけ 1 時間ごとに子として起動する．
//! ウィンドウも，エンジンへの接続も作らない．間隔・知らせるかの判断は crate::notice に置き，ここは OS の道具をつなぐだけ．
//! 通信は手動の「更新を確認」と同じ場所・同じ User-Agent・同じ上限で，GET だけをする(何も送らない)

use super::ffi::{net, notify};
use crate::catalog::{Catalog, Update};
use crate::notice::{self, Host, Notified};
use crate::strings::auto_update as text;
use crate::update::{self, Version};
use std::path::PathBuf;

/// 記録を置く場所．Windows は %LOCALAPPDATA%\haji.men\IME，Linux は $XDG_DATA_HOME(無ければ ~/.local/share)の下の haji.men/IME
fn folder() -> Option<PathBuf> {
    #[cfg(windows)]
    {
        notice::windows_folder(std::env::var_os("LOCALAPPDATA"))
    }
    #[cfg(not(windows))]
    {
        notice::linux_folder(std::env::var_os("XDG_DATA_HOME"), std::env::var_os("HOME"))
    }
}

struct System<'a> {
    settings: &'a Update,
    record: Option<PathBuf>,
}

impl Host for System<'_> {
    fn now(&self) -> u64 {
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map_or(0, |elapsed| elapsed.as_secs())
    }

    fn load(&self) -> Option<Vec<u8>> {
        notice::read_file(self.record.as_deref()?)
    }

    fn store(&self, bytes: &[u8]) -> bool {
        self.record
            .as_deref()
            .is_some_and(|path| notice::write_file(path, bytes))
    }

    fn can_notify(&self) -> bool {
        // 記録を置く場所が無ければ，同じ日に繰り返さない保証が無いので何もしない
        self.record.is_some() && notify::available()
    }

    fn fetch(&self) -> Option<Vec<u8>> {
        let settings = self.settings;
        let mut body = Vec::new();
        net::get(
            &settings.manifest_url,
            &update::user_agent(),
            settings.manifest_bytes,
            settings.manifest_timeout(),
            settings.manifest_timeout(),
            |chunk, _, _| {
                body.extend_from_slice(chunk);
                true
            },
        )
        .ok()?;
        Some(body)
    }

    fn notify(&self, version: Version, shown: &mut dyn FnMut()) -> Notified {
        notify::show(
            text::TITLE,
            &text::body(&version.to_string()),
            text::ACTION,
            self.settings.notice_lifetime(),
            shown,
        )
    }

    fn open_update(&self) {
        super::launch_settings(&[super::CHECK_FOR_UPDATES]);
    }
}

/// `--auto-check-update` で起動したときの動き
pub(super) fn run(catalog: &Catalog) {
    let settings = &catalog.update;
    let record =
        folder().and_then(|folder| notice::record_path(&folder, &settings.notice_file_name));
    let host = System { settings, record };
    let _ = notice::run(
        &host,
        settings.auto_check_interval,
        env!("CARGO_PKG_VERSION"),
    );
}
