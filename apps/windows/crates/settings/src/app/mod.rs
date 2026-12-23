//! 設定の画面のアプリ．エンジンへの接続とウィンドウをここで組み立てる(composition root)

// OS の呼び出し(ffi)・エンジンとのつなぎ方(link)・更新の流れ(update)は OS ごとのモジュールに置き，同じ名前と同じ関数で差し替える
// (Windows は Win32 と Direct2D，Linux は linux/ の GTK 3 と cairo)．ほかのモジュールは OS によらない
mod accessibility;
mod actions;
mod auto_update;
mod editor;
#[cfg(windows)]
mod ffi;
#[cfg(target_os = "linux")]
#[path = "linux/mod.rs"]
mod ffi;
mod import_sheet;
mod input_source;
#[cfg(windows)]
mod link;
#[cfg(target_os = "linux")]
#[path = "linux/link.rs"]
mod link;
mod page;
mod paint;
mod sheet;
mod theme;
#[cfg(windows)]
mod update;
#[cfg(target_os = "linux")]
#[path = "linux/update.rs"]
mod update;
mod window;
mod wizard;

use crate::catalog::{Catalog, Timing};
use crate::engine::{Done, Engine, EngineStore, NoReply};
use crate::sample::SampleEngine;
use ipc::client::Outcome;
use ipc::{RequestBody, ResponseBody};
use link::EngineClient;
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

/// エンジンに頼む接続(Windows は名前付きパイプ，Linux は Unix ドメインソケット)
pub struct Pipe {
    client: EngineClient,
    /// 応答を待つ時間(DefaultSettings.settingsAppResponseTimeout)
    timeout: Duration,
    /// ファイルの読み書きを待つ時間(DefaultSettings.settingsAppFileTimeout)
    file_timeout: Duration,
    /// 別のスレッドで応答を待っているファイルの読み書きの数
    waiting: Arc<AtomicUsize>,
}

impl Pipe {
    /// ふつうの要求の応答を待つ時間
    fn response_timeout(&self) -> Duration {
        // エンジンは要求を順に受けるので，ファイルを読んでいるあいだの要求はその後になる．
        // 読み終えるまで待つよう，ファイルの読み書きと同じだけ待つ
        if self.waiting.load(Ordering::Acquire) > 0 {
            self.file_timeout + self.timeout
        } else {
            self.timeout
        }
    }
}

impl Engine for Pipe {
    fn request(&self, body: RequestBody) -> Option<ResponseBody> {
        self.client.send(body).wait(self.response_timeout())
    }

    fn request_added(&self, body: RequestBody) -> Result<ResponseBody, NoReply> {
        match self.client.send(body).outcome(self.response_timeout()) {
            Outcome::Reply(response) => Ok(response),
            Outcome::TimedOut => Err(NoReply::TimedOut),
            Outcome::Unavailable => Err(NoReply::Closed),
        }
    }

    fn request_file(&self, body: RequestBody) -> Option<ResponseBody> {
        self.client.send(body).wait(self.file_timeout)
    }

    fn request_file_later(&self, body: RequestBody, done: Done) {
        let pending = self.client.send(body);
        let timeout = self.file_timeout;
        let waiting = Arc::clone(&self.waiting);
        waiting.fetch_add(1, Ordering::AcqRel);
        // スレッドを作れなければ，その場で待つ(done を取り戻して呼ぶ)
        let slot = Arc::new(Mutex::new(Some(done)));
        let thread_slot = Arc::clone(&slot);
        let thread_waiting = Arc::clone(&waiting);
        let spawned = std::thread::Builder::new()
            .name("settings-file-request".into())
            .spawn(move || {
                let response = pending.wait(timeout);
                thread_waiting.fetch_sub(1, Ordering::AcqRel);
                if let Some(done) = thread_slot.lock().ok().and_then(|mut slot| slot.take()) {
                    done(response);
                }
            });
        if spawned.is_err() {
            waiting.fetch_sub(1, Ordering::AcqRel);
            if let Some(done) = slot.lock().ok().and_then(|mut slot| slot.take()) {
                done(None);
            }
        }
    }
}

/// 設定の画面が頼む先．ふだんはエンジンのパイプ，--offline では見本のエンジン(書いた値は覚えるだけ)
pub enum Link {
    Pipe(Pipe),
    Sample(Box<SampleEngine>),
}

impl Engine for Link {
    fn request(&self, body: RequestBody) -> Option<ResponseBody> {
        match self {
            Link::Pipe(pipe) => pipe.request(body),
            Link::Sample(sample) => sample.request(body),
        }
    }

    fn request_added(&self, body: RequestBody) -> Result<ResponseBody, NoReply> {
        match self {
            Link::Pipe(pipe) => pipe.request_added(body),
            Link::Sample(sample) => sample.request_added(body),
        }
    }

    fn request_file(&self, body: RequestBody) -> Option<ResponseBody> {
        match self {
            Link::Pipe(pipe) => pipe.request_file(body),
            Link::Sample(sample) => sample.request_file(body),
        }
    }

    fn request_file_later(&self, body: RequestBody, done: Done) {
        match self {
            Link::Pipe(pipe) => pipe.request_file_later(body, done),
            Link::Sample(sample) => sample.request_file_later(body, done),
        }
    }
}

type Store = EngineStore<Link>;

fn connect(timing: &Timing) -> Option<Store> {
    let client = link::engine()?;
    Some(EngineStore::new(Link::Pipe(Pipe {
        client,
        timeout: timing.response_timeout(),
        file_timeout: timing.file_timeout(),
        waiting: Arc::new(AtomicUsize::new(0)),
    })))
}

/// エンジンにつながず，見本の値で開く(--offline．画面の確かめと見本の撮影)
fn connect_sample(_: &Timing) -> Option<Store> {
    Some(EngineStore::new(Link::Sample(Box::default())))
}

/// 起動の引数．--measure <ファイル> でウィンドウを出すまで・中身を出すまで・ページを開く・送る時間を測って書き，終える．
/// --theme light|dark で OS の設定によらず明暗を決め，--page <名前> で初めに開くページを決める(見本の撮影．
/// エンジンが入力メニューの「ユーザー辞書…」で --page dictionary を渡す)．
/// --offline ならエンジンにつながず，見本の値で開く．--register-word なら単語の登録の語と読みをエンジンから受け取る．
/// --check-for-updates なら情報のページで開き，情報のページの「更新を確認」を押したときと同じ確認を始める
fn options(started: std::time::Instant) -> window::Options {
    let arguments: Vec<String> = std::env::args().collect();
    parse_options(&arguments, started)
}

fn parse_options(arguments: &[String], started: std::time::Instant) -> window::Options {
    let value = |name: &str| {
        arguments
            .iter()
            .position(|argument| argument == name)
            .and_then(|index| arguments.get(index + 1))
    };
    let check_for_updates = arguments
        .iter()
        .any(|argument| argument == CHECK_FOR_UPDATES);
    let page = value("--page").and_then(|name| {
        crate::pages::Page::ALL
            .into_iter()
            .find(|page| format!("{page:?}").eq_ignore_ascii_case(name))
    });
    window::Options {
        started,
        theme: value("--theme").and_then(|theme| match theme.as_str() {
            "light" => Some(window::ForcedTheme::Light),
            "dark" => Some(window::ForcedTheme::Dark),
            "contrast" => Some(window::ForcedTheme::Contrast),
            _ => None,
        }),
        measure: value("--measure").map(std::path::PathBuf::from),
        snapshots: value(RENDER_SNAPSHOTS).map(std::path::PathBuf::from),
        // 見本の書き出しは見本のエンジンで開く(利用者の設定を読まない)
        offline: arguments
            .iter()
            .any(|argument| argument == OFFLINE || argument == RENDER_SNAPSHOTS),
        register_word: arguments.iter().any(|argument| argument == REGISTER_WORD),
        // 「更新を確認」のボタンと進み具合はバージョンの行にあるので，ページを決めていなければ情報のページで開く
        page: page.or(check_for_updates.then_some(crate::pages::Page::About)),
        check_for_updates,
    }
}

/// 初期設定ウィザードを開く引数．--setup-if-needed は済んでいれば何もしない(ログオンのたびに起動する)
pub(crate) const SETUP: &str = "--setup";
/// 初期設定ウィザードを，機能の紹介(前に閉じたページ)から開く
pub(crate) const TOUR: &str = "--tour";
const SETUP_IF_NEEDED: &str = "--setup-if-needed";
/// エンジンにつながずに見本の値で開く(開発用．画面の確かめと見本の撮影)
pub(crate) const OFFLINE: &str = "--offline";
/// すべてのページを明るい・暗い見た目で PNG に書き出して終える(--render-snapshots <書き出し先>．CI の Windows のジョブの成果物．
/// macOS の SnapshotRenderer と見比べる)．見本のエンジンで開く
const RENDER_SNAPSHOTS: &str = "--render-snapshots";
/// --render-snapshots と一緒に渡すと，初期設定の動きを，決めた時刻ごとの PNG に書き出す
const FILM: &str = "--film";
/// 情報のページで開き，「更新を確認」を押したときと同じ確認を始める(入力メニューの「更新を確認」．
/// macOS の入力メニューと情報のページが同じ更新用のアプリを起動するのと同じく，両方を同じ流れにする)
pub const CHECK_FOR_UPDATES: &str = "--check-for-updates";
/// 更新を入れ終えたときに，再起動するかを尋ねて終える(Windows のインストーラーが渡す．hajime.wxs の AskRestart)
#[cfg(windows)]
const UPDATED: &str = "--updated";
/// 単語の登録で開く(EngineService.settingsRegistrationArgument)．つながったら，エンジンが持っている語と読みを
/// ユーザー辞書の登録の欄に入れる．語と読みは入力内容なので引数では受け取らない
const REGISTER_WORD: &str = "--register-word";

/// 同じ実行ファイルを arguments で起動する(ウィザードから設定の画面，設定の画面からウィザードを開く)
pub(crate) fn launch_settings(arguments: &[&str]) {
    if let Ok(exe) = std::env::current_exe() {
        let _ = Command::new(exe)
            .args(arguments)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn();
    }
}

/// ウィザードを開くか．--setup と --tour なら開き，--setup-if-needed なら済んでいないときだけ開く
enum Mode {
    Settings,
    Setup,
    /// 済んでいるので何もしない
    Nothing,
}

fn mode(arguments: &[String]) -> Mode {
    if arguments
        .iter()
        .any(|argument| argument == SETUP || argument == TOUR)
    {
        Mode::Setup
    } else if arguments.iter().any(|argument| argument == SETUP_IF_NEEDED) {
        if ffi::setup_completed() {
            Mode::Nothing
        } else {
            Mode::Setup
        }
    } else {
        Mode::Settings
    }
}

/// --step <ページの名前> で初めに開くウィザードのページを決め，--offline でエンジンにつながずに見本の値で開く(見本の撮影)．
/// --render-snapshots <書き出し先> なら，すべてのページを PNG に書き出して終える
fn setup_options(started: std::time::Instant) -> wizard::Options {
    let window = options(started);
    let arguments: Vec<String> = std::env::args().collect();
    let value = |name: &str| {
        arguments
            .iter()
            .position(|argument| argument == name)
            .and_then(|index| arguments.get(index + 1))
            .cloned()
    };
    wizard::Options {
        started,
        theme: window.theme,
        page: value("--step"),
        tour: arguments.iter().any(|argument| argument == TOUR),
        snapshots: window.snapshots,
        film: arguments.iter().any(|argument| argument == FILM),
        input: if window.offline {
            Box::new(input_source::Unchecked)
        } else {
            input_source::system()
        },
        offline: window.offline,
    }
}

pub fn run() {
    let started = std::time::Instant::now();
    let arguments: Vec<String> = std::env::args().collect();
    // 更新の自動の確認．ウィンドウもエンジンへの接続も作らず，確かめて(知らせて)終わる
    if let Ok(catalog) = Catalog::load() {
        if arguments.contains(&catalog.update.auto_check_argument) {
            auto_update::run(&catalog);
            return;
        }
    }
    #[cfg(windows)]
    if arguments.iter().any(|argument| argument == UPDATED) {
        update::ask_restart();
        return;
    }
    // ログオンのたびの起動で，利用者の入力方式に Hajime IME を一度だけ加える(見本の値で開くときは加えない)
    if arguments.iter().any(|argument| argument == SETUP_IF_NEEDED)
        && !arguments.iter().any(|argument| argument == OFFLINE)
    {
        ffi::add_input_method_once();
    }
    let mode = mode(&arguments);
    if matches!(mode, Mode::Nothing) {
        return;
    }
    // 見本の書き出し(--render-snapshots)も見本の値で開く．エンジンを起動せず，つなぎにも行かない
    let options = options(started);
    let offline = options.offline;
    // 設定の画面と初期設定ウィザードは，それぞれ利用者のセッションで 1 つだけ動かす．すでに動いていれば，その
    // ウィンドウを前に出して終える(見本の値で開く確かめと計測は，動いている画面と別に開く)
    if !offline && options.measure.is_none() {
        let (instance, class) = match &mode {
            Mode::Setup => (ffi::SETUP_INSTANCE, wizard::CLASS),
            _ => (ffi::SETTINGS_INSTANCE, window::MAIN_CLASS),
        };
        if !ffi::claim_instance(instance) {
            ffi::activate_existing(instance, class);
            return;
        }
    }
    // エンジンの起動はウィンドウを出すのを待たせない(見本の値で開くときは起動しない)
    if !offline {
        let _ = std::thread::Builder::new()
            .name("engine-start".into())
            .spawn(link::start_engine);
    }
    // 画面を使う準備(Windows は DPI の扱いと COM，Linux は GTK)．画面につなげなければ終える
    if !ffi::prepare_ui() {
        return;
    }
    let Ok(catalog) = Catalog::load() else {
        return;
    };
    let opened = match mode {
        Mode::Setup => {
            let link = if offline { connect_sample } else { connect };
            wizard::open(catalog, link, setup_options(started)).is_some()
        }
        _ => {
            let link = if offline { connect_sample } else { connect };
            window::open(catalog, link, options).is_some()
        }
    };
    if !opened {
        return;
    }
    ffi::run_message_loop();
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::pages::Page;

    fn parse(arguments: &[&str]) -> window::Options {
        let arguments: Vec<String> = std::iter::once("hajime-settings.exe")
            .chain(arguments.iter().copied())
            .map(String::from)
            .collect();
        parse_options(&arguments, std::time::Instant::now())
    }

    #[test]
    fn 更新を確認の引数で情報のページを開いて確認を始める() {
        let options = parse(&[CHECK_FOR_UPDATES]);
        assert!(options.check_for_updates);
        assert_eq!(options.page, Some(Page::About));
        assert!(!options.offline);
        assert!(!options.register_word);
    }

    #[test]
    fn 見本の書き出しは見本の値で開く() {
        let options = parse(&[RENDER_SNAPSHOTS, "target/settings-snapshots"]);
        assert!(options.offline);
        assert_eq!(
            options.snapshots,
            Some(std::path::PathBuf::from("target/settings-snapshots"))
        );
    }

    #[test]
    fn 引数が無ければ確認を始めない() {
        let options = parse(&[]);
        assert!(!options.check_for_updates);
        assert_eq!(options.page, None);
    }

    #[test]
    fn ページを決めていればそのページで開いて確認を始める() {
        let options = parse(&["--page", "dictionary", CHECK_FOR_UPDATES]);
        assert!(options.check_for_updates);
        assert_eq!(options.page, Some(Page::Dictionary));
    }

    #[test]
    fn 更新を確認の引数ではウィザードを開かない() {
        let arguments = vec![
            "hajime-settings.exe".to_string(),
            CHECK_FOR_UPDATES.to_string(),
        ];
        assert!(matches!(mode(&arguments), Mode::Settings));
    }

    #[test]
    fn 入力メニューと同じ引数を受け取る() {
        assert_eq!(CHECK_FOR_UPDATES, "--check-for-updates");
    }
}
