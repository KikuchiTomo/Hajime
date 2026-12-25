#![forbid(unsafe_code)]

//! 初期設定ウィザードのウィンドウ(基本の設定と機能の紹介．11 章)．左に動く見本の舞台(stage)，右にページの題と設定(side)を置く．
//! 章・ページ・場面は design/onboarding/pages.json(crate::onboarding)，大きさ・動き・色は onboarding のトークンにある．
//! 機能は文ではなく見本の動きで伝える．説明の文は画面に出さず，読み上げに使う(nodes)．
//! 描き方は設定の画面と同じ(Direct2D か cairo・高コントラスト・読み上げ)．見本は場面のコマを時間で進め，止まっているコマのあいだは時計で次のコマを待つ．
//! 動きを減らす設定のときは，結果の分かる 1 コマを見せておく．
//! 「基本の設定」の値は章を終えるときにまとめて書き，機能の紹介の値は変えるたびに書く．見本の文字は記録しない

mod camera;
mod drawing;
mod nodes;
mod placement;
mod scene;
mod show;
mod side;
mod snapshot;
mod stage;

use super::ffi::d2d::{Graphics, Surface};
use super::ffi::os::{
    w, CW_USEDEFAULT, HWND, LPARAM, LRESULT, PCWSTR, VK_DOWN, VK_END, VK_ESCAPE, VK_F4, VK_HOME,
    VK_LEFT, VK_RETURN, VK_RIGHT, VK_SPACE, VK_TAB, VK_UP, WHEEL_DELTA, WINDOW_EX_STYLE, WM_APP,
    WM_CAPTURECHANGED, WM_CLOSE, WM_DESTROY, WM_DPICHANGED, WM_ERASEBKGND, WM_GETOBJECT,
    WM_KEYDOWN, WM_LBUTTONDOWN, WM_LBUTTONUP, WM_MOUSELEAVE, WM_MOUSEMOVE, WM_MOUSEWHEEL, WM_PAINT,
    WM_SETTINGCHANGE, WM_SIZE, WM_SYSCOLORCHANGE, WM_THEMECHANGED, WM_TIMER, WPARAM, WS_CAPTION,
    WS_MINIMIZEBOX, WS_OVERLAPPED, WS_SYSMENU,
};
use super::ffi::uia;
use super::ffi::{self, Window};
use super::input_source::{InputSource, InputState};
use super::paint::{Canvas, TextStyle};
use super::theme::{Color, Theme};
use super::window::ForcedTheme;
use super::Store;
use crate::catalog::{Catalog, Timing};
use crate::layout::Rect;
use crate::model::SettingsModel;
use crate::onboarding::player::{self, Frame, Pace};
use crate::onboarding::values::{self, Today, Values};
use crate::onboarding::{Guide, Page, PageKind, SettingKind, Variable};
use crate::ui::anim::{Easing, Tween};
use crate::ui::scroll::{self, Scroller};
use camera::Camera;
use serde_json::{json, Value};
use std::cell::RefCell;
use std::collections::BTreeSet;
use std::rc::Rc;
use std::sync::{Arc, Mutex};
use std::time::Instant;
use tokens::motion::onboarding as pace;
use tokens::motion::settings_windows as motion;
use tokens::size::onboarding as board;
use tokens::size::settings_windows as size;
use tokens::size::space;

pub const CLASS: PCWSTR = w!("hajime.setup");
/// 見本の次のコマを待つ時計
const DEMO_TIMER: usize = 1;
/// 読み込みのスレッドが終わった
const WM_LOADED: u32 = WM_APP + 100;
/// 終わりの場面を見せ終えた
const WM_CLOSE_NOW: u32 = WM_APP + 101;
/// 見たページと，最後に見たページの印の名前(利用者ごとの画面の状態．後ろにページの名前を付ける)
const SEEN: &str = "Tour.seen.";
const LAST: &str = "Tour.last.";

/// ページを替える動き(macOS の easeInOut)
const EASE_IN_OUT: Easing = Easing::new(0.42, 0.0, 0.58, 1.0);
/// 絵を出す動き(弾まずに柔らかく止まる曲線)
const SOFT: Easing = Easing::new(0.22, 1.0, 0.36, 1.0);
/// 舞台の窓とまわりの余白が収まる大きさ
const STAGE_ROOM: (f32, f32) = (1000.0, 690.0);
/// 窓を画面の真ん中より少し上に置くための，舞台のずれ
const STAGE_LIFT: f32 = 8.0;
/// 止まっているページで，光の面をゆっくり流す間隔(ミリ秒)
const DRIFT: f64 = 40.0;
/// テーマのカードの 1 行の数
const THEME_COLUMNS: usize = 3;

type Model = SettingsModel<Store>;
type Loaded = Arc<Mutex<Option<Model>>>;

/// 押せるもの．row はページの設定(set と more を続けたもの)の番号
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
enum Target {
    /// 控えめなボタン(あとで設定する・使用を開始・終了)
    Finish,
    /// 進み具合の点(ページの番号)
    Dot(usize),
    Back,
    Next,
    /// 入力ソースに追加
    AddInput,
    /// 章の一覧(章の番号)
    Chapter(usize),
    /// 機能の紹介の章の一覧に戻る
    Contents,
    /// 前に閉じたページから続ける
    Resume,
    /// 選択肢(カードか，並べたボタン)
    Choice(usize, usize),
    Theme(usize, usize),
    Switch(usize),
    Slider(usize),
    Menu(usize),
    /// 設定の画面のページを開く
    Edit(usize),
    EditPlace,
    Details,
    MenuItem(usize),
}

impl Target {
    /// 矢印のキーで中を選ぶ，1 つのまとまりか(Tab では選んでいるものだけに止まる)
    fn group(self) -> Option<usize> {
        match self {
            Target::Choice(row, _) | Target::Theme(row, _) => Some(row),
            _ => None,
        }
    }
}

/// 開いているメニュー(選択肢の多い設定)
struct Menu {
    row: usize,
    highlighted: usize,
    /// ウィンドウの座標
    rect: Rect,
    opened: Tween,
}

pub struct Options {
    pub started: Instant,
    pub theme: Option<ForcedTheme>,
    /// 初めに開くページの名前
    pub page: Option<String>,
    /// 機能の紹介の，前に閉じたページから開く
    pub tour: bool,
    /// すべてのページを PNG に書き出して終える
    pub snapshots: Option<std::path::PathBuf>,
    /// 書き出すのを，止まったページでなく，動きの途中の絵にする
    pub film: bool,
    /// 見本の値で開く(利用者の設定と印を読まず，書かない)
    pub offline: bool,
    pub input: Box<dyn InputSource>,
}

struct Wizard {
    window: Window,
    graphics: Graphics,
    surface: Surface,
    theme: Theme,
    forced_theme: Option<ForcedTheme>,
    mica: bool,
    animations: bool,
    catalog: Catalog,
    connect: fn(&Timing) -> Option<Store>,
    offline: bool,
    model: Option<Model>,
    /// 製品の既定の値．エンジンの準備が終わるまで，見本を動かすのに使う(書き込まない)
    defaults: Option<Model>,
    loaded: Loaded,
    loading: bool,
    guide: Rc<Guide>,
    page: usize,
    values: Values,
    seen: BTreeSet<usize>,
    /// 前に閉じたか，一覧に戻る前に見ていたページ
    resume: Option<usize>,
    details_open: bool,
    /// 見本のコマと，動きを減らすときに見せるコマの番号
    frames: Vec<Frame>,
    stills: Vec<usize>,
    /// 今のコマと，見せ始めた時(ミリ秒)
    frame: usize,
    frame_started: f64,
    /// 入力中の文字・確定した文字・ウィンドウが替わった時(動きに使う)
    text_changed: f64,
    commit_changed: f64,
    panel_changed: f64,
    /// コマごとの構図(機能の紹介で，ウィンドウか絵の出るページだけ)と，移る前の構図と，移り始めた時
    cameras: Vec<Camera>,
    camera_from: Camera,
    camera_changed: f64,
    /// 終わりの案内だけのウィンドウにしたか
    is_hint: bool,
    /// ページを替える動き
    fade: Tween,
    /// スイッチのつまみの動き(行の番号ごと．0 はオフ，1 はオン)
    knobs: Vec<(usize, Tween)>,
    hovers: Vec<(Target, Tween)>,
    scroll: Scroller,
    focus: Target,
    focus_visible: bool,
    hover: Option<Target>,
    pressed: Option<Target>,
    menu: Option<Menu>,
    /// スライダーを動かしている行と途中の値(放したら選ぶ)
    dragging: Option<(usize, f64)>,
    failed: bool,
    stage: stage::Stage,
    /// 光の面の舞台．高コントラストと，書体を読めないときは使わず，今までの画面で見せる
    show: Option<show::Theatre>,
    faces: Option<Rc<show::glyph::Faces>>,
    /// 画像の書き出しで決める，舞台の大きさ(ふだんはウィンドウの大きさ)
    fixed_area: Option<(f32, f32)>,
    /// 動きの書き出しで使う時計(ふだんは開いてからの時間)
    film_clock: Option<f64>,
    /// 押した所(舞台の座標)．色はここから広がる
    pointed: Option<(f32, f32)>,
    input: Box<dyn InputSource>,
    input_state: InputState,
    /// 入力ソースに足せなかった
    input_failed: bool,
    /// 終える前の案内(日本語を打てないことと，勧める切り替えキー)を見せたか
    input_shown: bool,
    /// 製品の既定のキーがキーボードに無いときに勧める，入力モードの切り替えキー
    recommended_switch: Option<&'static str>,
    started: Instant,
}

thread_local! {
    static WIZARD: RefCell<Option<Wizard>> = const { RefCell::new(None) };
    /// ウィンドウがまだあるか(ボタンでウィンドウを閉じたあとに描かない)
    static WIZARD_ALIVE: std::cell::Cell<bool> = const { std::cell::Cell::new(true) };
}

fn with_wizard<T>(f: impl FnOnce(&mut Wizard) -> T) -> Option<T> {
    WIZARD.with(|cell| {
        let mut borrowed = cell.try_borrow_mut().ok()?;
        borrowed.as_mut().map(f)
    })
}

fn is_alive() -> bool {
    WIZARD_ALIVE.with(std::cell::Cell::get)
}

/// ウィザードのウィンドウを開く．二重に開かないことは起動のとき(mod.rs の run)に決めている
pub fn open(
    catalog: Catalog,
    connect: fn(&Timing) -> Option<Store>,
    options: Options,
) -> Option<Window> {
    let mut guide = Guide::load().ok()?;
    guide.limit(if cfg!(windows) { "win" } else { "linux" });
    let choices = options.input.switch_choices();
    guide.offer(values::SWITCH, &choices.values);
    let guide = Rc::new(guide);
    ffi::register_class(CLASS, Some(procedure), false);
    let window = ffi::create(
        WINDOW_EX_STYLE::default(),
        CLASS,
        &guide.ui.window_title,
        WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX,
        (CW_USEDEFAULT, CW_USEDEFAULT, CW_USEDEFAULT, CW_USEDEFAULT),
        None,
        0,
    )?;
    let dpi = ffi::dpi(window);
    let theme = match options.theme {
        Some(forced) => forced.theme(dpi),
        None => Theme::load(dpi),
    };
    let marked = |prefix: &str| -> BTreeSet<usize> {
        if options.offline {
            return BTreeSet::new();
        }
        (0..guide.pages.len())
            .filter(|index| ffi::user_switch(&format!("{prefix}{}", guide.pages[*index].id)))
            .collect()
    };
    let tour = guide.chapter_pages(0).end;
    // 前に閉じた，機能の紹介のページ(終わりのページは除く)
    let resume = marked(LAST)
        .into_iter()
        .find(|index| *index >= tour && index + 1 < guide.pages.len());
    let page = options
        .page
        .as_deref()
        .and_then(|id| guide.page_index(id))
        .or_else(|| {
            // 機能の紹介は，章の一覧から始める
            let contents = guide.contents();
            options.tour.then(|| contents.unwrap_or(tour))
        })
        .unwrap_or(0);
    let wizard = Wizard {
        window,
        graphics: Graphics::new().ok()?,
        surface: Surface::new(window),
        theme,
        forced_theme: options.theme,
        mica: false,
        animations: ffi::animations_enabled(),
        catalog,
        connect,
        offline: options.offline,
        model: None,
        defaults: None,
        loaded: Arc::new(Mutex::new(None)),
        loading: false,
        seen: marked(SEEN),
        resume,
        guide,
        page,
        values: Values::new(today()),
        details_open: false,
        frames: Vec::new(),
        stills: Vec::new(),
        frame: 0,
        frame_started: 0.0,
        text_changed: 0.0,
        commit_changed: f64::NEG_INFINITY,
        panel_changed: 0.0,
        cameras: Vec::new(),
        camera_from: Camera {
            scale: 1.0,
            x: 0.0,
            y: 0.0,
        },
        camera_changed: f64::NEG_INFINITY,
        is_hint: false,
        fade: Tween::fixed(1.0),
        knobs: Vec::new(),
        hovers: Vec::new(),
        scroll: Scroller::default(),
        focus: Target::Next,
        focus_visible: false,
        hover: None,
        pressed: None,
        menu: None,
        dragging: None,
        failed: false,
        stage: stage::Stage::default(),
        show: None,
        faces: None,
        fixed_area: None,
        film_clock: None,
        pointed: None,
        input_state: options.input.state(),
        input: options.input,
        recommended_switch: choices.recommended,
        input_failed: false,
        input_shown: false,
        started: options.started,
    };
    WIZARD.with(|cell| *cell.borrow_mut() = Some(wizard));
    uia::install(uia::Hooks {
        nodes: || with_wizard(|wizard| wizard.nodes()).unwrap_or_default(),
        act: |id, act| {
            with_wizard(|wizard| wizard.act(id, act));
        },
    });
    with_wizard(|wizard| {
        wizard.raise_stage();
        wizard.apply_theme();
        wizard.fit_window();
        wizard.center_window();
        wizard.defaults = super::connect_sample(&wizard.catalog.timing)
            .and_then(|store| SettingsModel::load(store, &wizard.catalog).ok())
            .and_then(|mut model| model.restore_defaults().ok().map(|()| model));
        wizard.values.templates = wizard.expanded_templates();
        wizard.find_preset();
        if wizard.offline {
            let model = (wizard.connect)(&wizard.catalog.timing)
                .and_then(|store| SettingsModel::load(store, &wizard.catalog).ok());
            wizard.use_model(model);
        } else {
            wizard.start_loading();
        }
        wizard.enter(page);
        wizard.open_stage();
    });
    if let Some(directory) = options.snapshots {
        with_wizard(|wizard| {
            if options.film {
                wizard.write_film(&directory);
            } else {
                wizard.write_snapshots(&directory);
            }
        });
        // ウィンドウは見せていないので，呼ぶ側はメッセージを待たずに，このままプロセスを終える
        return None;
    }
    // 最初の 1 枚を描いてから出す(白いフレームを見せない)
    ffi::cloak(window, true);
    ffi::show_default(window);
    ffi::raise(window);
    with_wizard(Wizard::paint);
    ffi::cloak(window, false);
    Some(window)
}

/// 舞台の白い面の上の設定の色．明るい見た目にして，目立たせる色は墨の色にする
fn stage_theme(dpi: u32) -> Theme {
    let mut theme = Theme::fixed(false, dpi);
    let ink = tokens::Rgb {
        red: 0x17,
        green: 0x15,
        blue: 0x1F,
    };
    let palette = &mut theme.palette;
    palette.accent = ink;
    palette.accent_hover = tokens::Rgb {
        red: 0x3A,
        green: 0x36,
        blue: 0x48,
    };
    palette.accent_pressed = tokens::Rgb {
        red: 0x52,
        green: 0x4D,
        blue: 0x62,
    };
    palette.text = ink;
    palette.text_secondary = tokens::Rgb {
        red: 0x6A,
        green: 0x65,
        blue: 0x58,
    };
    theme
}

/// 今日の日付(地方時)
fn today() -> Today {
    let seconds = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0, |elapsed| elapsed.as_secs());
    let universal = values::utc_fields(seconds);
    let [year, month, day, ..] = ffi::local_time(universal).unwrap_or(universal);
    Today { year, month, day }
}

fn inside(rect: &Rect, x: f32, y: f32) -> bool {
    x >= rect.x && x < rect.max_x() && y >= rect.y && y < rect.max_y()
}

/// 設定を読み終えるまで「次へ」を押せないページか(値を選ぶページと，選んだ値で始めるページ)
fn needs_settings(page: &Page) -> bool {
    page.kind == Some(PageKind::Welcome) || !page.set.is_empty()
}

impl Wizard {
    fn now(&self) -> f64 {
        if let Some(clock) = self.film_clock {
            return clock;
        }
        self.started.elapsed().as_secs_f64() * 1000.0
    }

    fn duration(&self, milliseconds: f32) -> f64 {
        if self.animations {
            f64::from(milliseconds)
        } else {
            0.0
        }
    }

    fn size(&self) -> (f32, f32) {
        let (width, height) = ffi::client_size(self.window);
        (self.theme.dip(width), self.theme.dip(height))
    }

    fn current_page(&self) -> &Page {
        &self.guide.pages[self.page]
    }

    fn chapter(&self) -> usize {
        self.guide.chapter_of(self.page)
    }

    /// 舞台を作る．使えないときは，今までの画面のままにする
    fn raise_stage(&mut self) {
        if self.theme.high_contrast {
            self.show = None;
            return;
        }
        let seed = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map_or(1, |elapsed| {
                u64::from(elapsed.subsec_nanos()) + elapsed.as_secs()
            });
        self.show = show::Theatre::new(seed, !self.animations);
        self.faces = self.show.as_ref().map(|show| Rc::clone(&show.faces));
        if self.show.is_some() {
            ffi::fill_screen(self.window);
            self.theme = stage_theme(self.theme.dpi);
        }
    }

    /// 開いたページから舞台を始める(初めのページなら，始まりの場面から)
    fn open_stage(&mut self) {
        let (now, facts, scene) = (self.now(), self.facts(), self.scene_id(self.page));
        let first = self.page == 0;
        if let Some(show) = &mut self.show {
            show.set_facts(facts, now, None);
            show.step(now);
            if first {
                show.start(now);
            } else {
                show.settle(scene);
            }
        }
    }

    /// 舞台として描く範囲(舞台の座標)．窓のまわりも，画面の端まで暗い舞台にする
    fn stage_area(&self) -> Rect {
        let (width, height) = self.fixed_area.unwrap_or_else(|| self.size());
        Rect::new(
            (show::STAGE.0 - width) / 2.0,
            (show::STAGE.1 - height) / 2.0 + STAGE_LIFT,
            width,
            height,
        )
    }

    /// 今のページを，舞台の上の新しい形で見せるか
    fn uses_scene(&self) -> bool {
        self.show.is_some()
    }

    /// 窓の左上の，ウィンドウの中での位置
    fn window_origin(&self) -> (f32, f32) {
        if self.show.is_none() {
            return (0.0, 0.0);
        }
        let area = self.stage_area();
        (show::WINDOW.x - area.x, show::WINDOW.y - area.y)
    }

    /// 中の大きさがトークンの大きさになるよう，ウィンドウの大きさを決める．画面に入り切らないときは，全体を同じ割合で縮める
    fn fit_window(&mut self) {
        if self.show.is_some() {
            // 舞台は画面いっぱい．窓とまわりの余白が入り切らない画面でだけ縮める
            let (width, height) = ffi::client_size(self.window);
            if width < 2 || height < 2 {
                return;
            }
            let natural = ffi::dpi(self.window) as f32;
            let fit = (width as f32 / STAGE_ROOM.0).min(height as f32 / STAGE_ROOM.1)
                * ffi::BASE_DPI as f32;
            let dpi = natural.min(fit).max(ffi::BASE_DPI as f32 / 2.0) as u32;
            if dpi != self.theme.dpi {
                self.reload_theme(dpi);
            }
            return;
        }
        let dpi = placement::fitting_dpi(
            ffi::dpi(self.window),
            ffi::work_area(self.window),
            ffi::frame_size(self.window),
            (board::WIDTH, board::HEIGHT),
        );
        if dpi != self.theme.dpi {
            self.reload_theme(dpi);
        }
        let width = self.theme.px(board::WIDTH);
        let height = self.theme.px(board::HEIGHT);
        ffi::resize(self.window, width, height);
        let (client_width, client_height) = ffi::client_size(self.window);
        ffi::resize(
            self.window,
            width * 2 - client_width,
            height * 2 - client_height,
        );
    }

    /// 今ある画面の，使える範囲の真ん中に置く．OS に任せると，開くたびに右下へずれ，下の「次へ」が画面の外に出る
    fn center_window(&self) {
        if self.show.is_some() {
            return;
        }
        let Some((width, height)) = ffi::outer_size(self.window) else {
            return;
        };
        let (x, y) = placement::centered(ffi::work_area(self.window), (width, height));
        ffi::place(self.window, x, y, width, height);
    }

    /// 使える範囲からはみ出していれば，入る所まで動かす．入っていれば，利用者の置いた場所のままにする
    fn keep_inside(&self) {
        if self.show.is_some() {
            return;
        }
        let Some((width, height)) = ffi::outer_size(self.window) else {
            return;
        };
        let corner = ffi::outer_corner(self.window);
        let (x, y) = placement::inside(ffi::work_area(self.window), corner, (width, height));
        if (x, y) != corner {
            ffi::place(self.window, x, y, width, height);
        }
    }

    fn apply_theme(&mut self) {
        ffi::set_dark_title_bar(self.window, self.theme.dark);
        // 舞台は，後ろのデスクトップをそのまま透かす
        let staged = self.show.is_some();
        self.mica = ffi::set_mica(self.window, !staged && !self.theme.high_contrast);
        if let Some(show) = &mut self.show {
            show.set_sheer(ffi::see_through(self.window));
        }
        self.stage.reset();
    }

    fn reload_theme(&mut self, dpi: u32) {
        self.theme = match self.forced_theme {
            Some(forced) => forced.theme(dpi),
            None => Theme::load(dpi),
        };
        self.animations = ffi::animations_enabled();
        if self.staged() && !self.theme.high_contrast {
            self.theme = stage_theme(dpi);
            let calm = !self.animations;
            if let Some(show) = &mut self.show {
                show.set_calm(calm);
            }
        }
        self.apply_theme();
        ffi::invalidate(self.window);
    }

    // MARK: - 読み込み

    fn start_loading(&mut self) {
        if self.loading {
            return;
        }
        self.loading = true;
        let connect = self.connect;
        let catalog = self.catalog.clone();
        let loaded = Arc::clone(&self.loaded);
        let window = self.window.0 as isize;
        let spawned = std::thread::Builder::new()
            .name("setup-loader".into())
            .spawn(move || {
                // つながるまで，このスレッドで待って試し直す．ウィンドウの時計(WM_TIMER)は，描き直しが続くあいだ届かない
                let model = loop {
                    let model = connect(&catalog.timing)
                        .and_then(|store| SettingsModel::load(store, &catalog).ok());
                    match model {
                        Some(model) => break model,
                        None => std::thread::sleep(catalog.timing.reconnect_interval()),
                    }
                };
                if let Ok(mut slot) = loaded.lock() {
                    *slot = Some(model);
                }
                ffi::post(HWND(window as *mut _), WM_LOADED, 0, 0);
            });
        if spawned.is_err() {
            self.loading = false;
        }
    }

    fn finish_loading(&mut self) {
        self.loading = false;
        let Some(model) = self.loaded.lock().ok().and_then(|mut slot| slot.take()) else {
            return;
        };
        self.use_model(Some(model));
        self.restart();
        let (now, facts) = (self.now(), self.facts());
        if let Some(show) = &mut self.show {
            show.step(now);
            show.set_facts(facts, now, None);
        }
        // 押せるようになったことを，画面の読み上げにも伝える
        uia::focus_changed(self.window, self.focus_node());
        ffi::invalidate(self.window);
    }

    fn use_model(&mut self, model: Option<Model>) {
        self.model = model;
        self.find_preset();
        self.values.templates = self.expanded_templates();
        // 初めての設定では，勧めるキーを選んでおく(済んでいれば，今のキーのまま)
        if let Some(switch) = self.recommended_switch {
            let first = self.offline || !ffi::setup_completed_before();
            if self.model.is_some() && first {
                self.values.choose(values::SWITCH, json!(switch));
            }
        }
    }

    /// 見本に出す書式と，その今の値．営業日や祝日も数えるので，エンジンに求めてもらう．
    /// つながらないときと見本の値で開いたときは，設定の画面のチップと同じ，決めておいた例にする
    fn expanded_templates(&self) -> std::collections::BTreeMap<String, String> {
        let templates = self
            .guide
            .pages
            .iter()
            .flat_map(|page| page.vars.values())
            .filter_map(|variable| match variable {
                Variable::Template { template } => Some(template.clone()),
                _ => None,
            })
            .chain(self.guide.pages.iter().flat_map(drawing::chip_codes));
        let live = |template: &str| {
            let results = self
                .model
                .as_ref()?
                .store()
                .preview_macros("", "", template);
            results.ok()?.into_iter().find(|text| text != template)
        };
        templates
            .map(|template| {
                let value = live(&template).unwrap_or_else(|| drawing::example(&template));
                (template, value)
            })
            .collect()
    }

    /// 今のキー設定の表と同じプリセットを調べる(切り替えキーの行は，プリセットの違いに数えない)
    fn find_preset(&mut self) {
        self.values.preset = self.reader().and_then(|model| {
            let current = values::with_switch(model.value("keymap"), values::SWITCH_SINGLE);
            crate::strings::keys::PRESETS
                .iter()
                .find(|(preset, _)| {
                    model
                        .store()
                        .read_keymap_preset(preset)
                        .ok()
                        .and_then(|fields| fields.get("keymap").cloned())
                        .is_some_and(|keymap| {
                            values::with_switch(Some(&keymap), values::SWITCH_SINGLE) == current
                        })
                })
                .map(|(preset, _)| (*preset).to_string())
        });
    }

    /// 選ぶものを出せるか(エンジンから値を読んだ)
    fn ready(&self) -> bool {
        self.model.is_some()
    }

    // MARK: - 設定の値

    /// ページの設定の名前(すぐ見せるもの，詳細設定の順)
    fn rows(&self) -> Vec<&str> {
        let page = self.current_page();
        if page.kind == Some(PageKind::Ready) && self.guides_switch() {
            return vec![values::SWITCH];
        }
        page.set
            .iter()
            .chain(&page.more)
            .map(String::as_str)
            .collect()
    }

    fn row_name(&self, row: usize) -> Option<String> {
        self.rows().get(row).map(|name| (*name).to_string())
    }

    fn value(&self, name: &str) -> Option<Value> {
        self.values.current(self.model.as_ref()?, name)
    }

    fn number(&self, name: &str) -> f64 {
        self.value(name)
            .and_then(|value| value.as_f64())
            .unwrap_or(0.0)
    }

    /// 入力モードの切り替え方(見本のキーの名前に使う)
    fn switch(&self) -> String {
        self.shown(values::SWITCH)
            .and_then(|value| value.as_str().map(str::to_string))
            .unwrap_or_default()
    }

    fn is_on(&self, name: &str) -> bool {
        self.value(name).and_then(|value| value.as_bool()) == Some(true)
    }

    /// 見本で使う値
    fn shown(&self, name: &str) -> Option<Value> {
        self.values.shown(self.reader()?, self.current_page(), name)
    }

    /// 見本で読む値の元．まだ読めていなければ，製品の既定
    fn reader(&self) -> Option<&Model> {
        self.model.as_ref().or(self.defaults.as_ref())
    }

    /// 値を選ぶ．基本の設定では章を終えるときに，ほかではすぐに書く
    fn set(&mut self, name: &str, value: Value) {
        if self.value(name).as_ref() == Some(&value) && name != "theme" {
            return;
        }
        if self.chapter() == 0 {
            self.values.choose(name, value);
        } else {
            self.failed = !self.write_now(name, &value);
            if !self.failed {
                self.values.touch(name);
            }
        }
        self.stage.reset();
        self.restart();
        let (now, facts, at) = (self.now(), self.facts(), self.pointed);
        if let Some(show) = &mut self.show {
            show.step(now);
            show.set_facts(facts, now, at);
        }
    }

    fn write_now(&mut self, name: &str, value: &Value) -> bool {
        let Some(model) = &mut self.model else {
            return false;
        };
        if name == values::PRESET {
            // 切り替えキーの選び方は，プリセットを替えても残す
            let switch = values::switch_style(model.value("keymap"));
            let written = value
                .as_str()
                .is_some_and(|preset| super::actions::load_preset(model, preset).is_ok());
            let kept = switch == values::SWITCH_SINGLE || {
                let keymap = values::with_switch(model.value("keymap"), switch);
                model.set("keymap", keymap).is_ok()
            };
            self.find_preset();
            return written && kept;
        }
        let changes = Values::changes_for(model, name, value);
        write(model, &changes)
    }

    /// 基本の設定で選んだ値をまとめて書く．書けなければ誤りを出して false
    fn save(&mut self) -> bool {
        let Some(model) = &mut self.model else {
            return true;
        };
        let changes = self.values.pending_changes(model);
        self.failed = !write(model, &changes);
        if self.failed {
            ffi::invalidate(self.window);
            return false;
        }
        self.values.saved();
        self.find_preset();
        true
    }

    // MARK: - ページ

    /// index のページを開いた状態にする
    fn enter(&mut self, index: usize) {
        self.page = index;
        self.details_open = false;
        self.scroll = Scroller::default();
        self.hover = None;
        self.menu = None;
        self.knobs.clear();
        self.focus = Target::Next;
        self.seen.insert(index);
        if self.current_page().kind == Some(PageKind::Ready) {
            self.input_state = self.input.state();
            self.input_shown = true;
        }
        self.restart();
    }

    /// 切り替えキーを勧める環境で，そのページを見ていないか(基本の設定の最後のページで選べるようにする)
    fn guides_switch(&self) -> bool {
        self.recommended_switch.is_some()
            && self
                .guide
                .page_index("switch")
                .is_some_and(|page| !self.seen.contains(&page))
    }

    /// 日本語をまだ打てないか，切り替えキーを知らない人が終えようとしたら，一度だけ，基本の設定の最後のページの案内を見せる．見せたら true
    fn guides_input(&mut self) -> bool {
        self.input_state = self.input.state();
        if self.input_shown || !(self.input_state.needs_guide() || self.guides_switch()) {
            return false;
        }
        let ready = self
            .guide
            .pages
            .iter()
            .position(|page| page.kind == Some(PageKind::Ready));
        let Some(ready) = ready else {
            return false;
        };
        self.go(ready);
        true
    }

    fn add_input(&mut self) {
        self.input_failed = !self.input.add();
        self.input_state = self.input.state();
        // 案内が消えたら，次に押すものへ移す
        if self.input_state != InputState::Missing {
            self.focus = Target::Next;
        }
        self.measure_scroll();
        uia::focus_changed(self.window, self.focus_node());
    }

    /// 見たことと，最後に見たページを覚える
    fn remember(&self, previous: usize) {
        if self.offline {
            return;
        }
        let id = |index: usize| &self.guide.pages[index].id;
        ffi::set_user_switch(&format!("{SEEN}{}", id(self.page)), true);
        if previous != self.page {
            ffi::set_user_switch(&format!("{LAST}{}", id(previous)), false);
        }
        ffi::set_user_switch(&format!("{LAST}{}", id(self.page)), true);
    }

    fn go(&mut self, index: usize) {
        if index >= self.guide.pages.len() {
            return;
        }
        // 基本の設定から機能の紹介へ移るときに，選んだ値を書いて初期設定を済ませたことにする
        let leaves = self.guide.chapter_of(index) > 0
            || self.guide.pages[index].kind == Some(PageKind::Contents);
        if self.chapter() == 0 && leaves {
            if !self.save() {
                return;
            }
            // 設定を読めないまま先を見ただけなら，初期設定は済んでいない
            if self.ready() {
                self.complete();
            }
        }
        let previous = self.page;
        let now = self.now();
        self.enter(index);
        self.remember(previous);
        self.fade = Tween::new(0.0, 1.0, now, self.duration(pace::PAGE), EASE_IN_OUT);
        let (facts, scene) = (self.facts(), self.scene_id(index));
        if let Some(show) = &mut self.show {
            show.step(now);
            show.set_facts(facts, now, None);
            show.go(scene, now);
        }
        // 収まらないページは，スクロールできることが分かるよう一度スクロールバーを出す
        self.measure_scroll();
        if self.scroll.can_scroll() {
            self.scroll.scroll_by(0.0, now);
        }
        uia::focus_changed(self.window, self.focus_node());
    }

    fn complete(&self) {
        if !self.offline {
            ffi::set_setup_completed();
        }
    }

    /// 選んだ値を書いて閉じる
    fn finish(&mut self) {
        // 値を読めていないあいだも閉じられる(選んだ値は無い)
        if self.save() {
            self.complete();
            if !self.guides_input() {
                self.leave();
            }
        }
    }

    /// 閉じる．基本の設定を終えたときは，窓が「あ」になって入力モードの表示の所へ飛ぶ．
    /// 機能の紹介を終えたときは，窓の光が画面に広がってから消える
    fn leave(&mut self) {
        let now = self.now();
        let target = self.mode_place();
        let kind = self.current_page().kind;
        let Some(show) = &mut self.show else {
            ffi::destroy(self.window);
            return;
        };
        show.step(now);
        match kind {
            // 機能の紹介を見ずに終える人には，どこから見られるかを知らせる
            Some(PageKind::Ready) => {
                show.finish(target, now);
                show.announce(&self.guide.ui.tour_place);
            }
            Some(PageKind::End) => show.farewell(now),
            _ => {
                ffi::destroy(self.window);
                return;
            }
        }
        ffi::invalidate(self.window);
    }

    /// 主なボタン．最後のページのほかは，いつも次のページ(章の終わりでは次の章)へ進む
    fn advance_page(&mut self) {
        match self.current_page().kind {
            Some(PageKind::End) => self.finish(),
            _ => self.go(self.page + 1),
        }
    }

    /// 控えめなボタンの名前．基本の設定では「あとで設定する」，終わりでは「使用を開始」
    fn close_label(&self) -> &str {
        let ui = &self.guide.ui;
        match self.current_page().kind {
            Some(PageKind::Ready) => &ui.start,
            Some(PageKind::Contents) => &ui.finish,
            _ if self.chapter() == 0 => &ui.later,
            _ => &ui.finish,
        }
    }

    fn next_label(&self) -> &str {
        match self.current_page().kind {
            Some(PageKind::End) => &self.guide.ui.start,
            Some(PageKind::Ready) if self.staged() => &self.guide.ui.see_tour,
            Some(PageKind::Contents) => &self.guide.ui.from_first,
            _ => &self.guide.ui.next,
        }
    }

    // MARK: - 見本

    /// コマを作り直して初めから見せる
    fn restart(&mut self) {
        let frames = player::frames(
            self.current_page(),
            &|name| self.shown(name),
            &Pace::tokens(),
        );
        self.stills = player::stills(&frames);
        self.frames = frames;
        self.stage.restarted();
        self.plan_cameras();
        let now = self.now();
        // 動きを減らすときは，ウィンドウの出ている最後の場面を見せておく
        let still = self
            .stills
            .iter()
            .rev()
            .find(|index| self.frames[**index].panel.is_some())
            .or(self.stills.last())
            .copied();
        self.frame = if self.is_still() {
            still.unwrap_or(0)
        } else {
            0
        };
        self.frame_started = now;
        self.text_changed = f64::NEG_INFINITY;
        self.commit_changed = f64::NEG_INFINITY;
        self.panel_changed = f64::NEG_INFINITY;
        self.camera_changed = f64::NEG_INFINITY;
        ffi::kill_timer(self.window, DEMO_TIMER);
        ffi::invalidate(self.window);
    }

    /// 動きを減らす設定で，場面を 1 コマずつ見せているか
    fn is_still(&self) -> bool {
        !self.animations
    }

    /// 時間でコマを進めるか
    fn plays(&self) -> bool {
        !self.frames.is_empty() && !self.is_still()
    }

    /// 次のコマの番号(終わりまで来たら初めに戻る)
    fn next_frame(&self) -> usize {
        if self.frame + 1 < self.frames.len() {
            self.frame + 1
        } else {
            0
        }
    }

    /// 今のコマを見せておく時間(繰り返す前は少し長くする)
    fn frame_length(&self) -> f64 {
        let last = self.frame + 1 == self.frames.len();
        self.frames
            .get(self.frame)
            .map_or(0.0, |frame| frame.duration)
            + if last { f64::from(pace::LOOP_GAP) } else { 0.0 }
    }

    fn frame_ended(&self, now: f64) -> bool {
        now - self.frame_started >= self.frame_length()
    }

    /// 時間の過ぎたコマを進める
    fn advance(&mut self, now: f64) {
        if !self.plays() {
            return;
        }
        while self.frame_ended(now) {
            let next = self.next_frame();
            let started = self.frame_started + self.frame_length();
            self.show_frame(next, started);
            // 長く止まっていた(ウィンドウを隠していた)ときは，今から続ける
            if now - self.frame_started > self.frame_length() + f64::from(pace::LOOP_GAP) {
                self.frame_started = now;
            }
        }
    }

    fn show_frame(&mut self, next: usize, started: f64) {
        self.move_camera(next, started);
        let kind = |frame: &Frame| frame.panel_kind().map(String::from);
        let (old, new) = (&self.frames[self.frame], &self.frames[next]);
        if old.marked != new.marked || next == 0 {
            self.text_changed = started;
        }
        if new.committed.chars().count() > old.committed.chars().count() && new.marked.is_empty() {
            self.commit_changed = started;
        }
        if kind(old) != kind(new) || next == 0 {
            self.panel_changed = started;
        }
        self.frame = next;
        self.frame_started = started;
    }

    // MARK: - 操作

    fn open_menu(&mut self, row: usize) {
        let Some(control) = self.side_target_rect(Target::Menu(row)) else {
            return;
        };
        let Some(setting) = self
            .row_name(row)
            .and_then(|name| self.guide.settings.get(&name))
        else {
            return;
        };
        let current = self.row_name(row).and_then(|name| self.value(&name));
        let selected = setting
            .options
            .iter()
            .position(|option| current.as_ref() == Some(&json!(option.value)))
            .unwrap_or(0);
        let widest = setting
            .options
            .iter()
            .map(|option| {
                self.measured(|measure| measure.width(option.label.text(), TextStyle::Body))
            })
            .fold(0.0, f32::max);
        let width = control
            .width
            // 項目の左の選んでいる印の分(group)も空ける
            .max(widest + size::FIELD_PADDING_X * 2.0 + size::FLYOUT_PADDING * 2.0 + space::GROUP);
        let height =
            setting.options.len() as f32 * size::FLYOUT_ITEM_HEIGHT + size::FLYOUT_PADDING * 2.0;
        let (_, window_height) = self.size();
        // 選んでいる項目がボタンに重なる位置に開く(WinUI の ComboBox と同じ)．ウィンドウからははみ出さない
        let top = (control.y + (control.height - size::FLYOUT_ITEM_HEIGHT) / 2.0
            - size::FLYOUT_PADDING
            - selected as f32 * size::FLYOUT_ITEM_HEIGHT)
            .min(window_height - height - size::CONTROL_GAP)
            .max(size::CONTROL_GAP);
        let now = self.now();
        self.menu = Some(Menu {
            row,
            highlighted: selected,
            rect: Rect::new(control.max_x() - width, top, width, height),
            opened: Tween::new(
                0.0,
                1.0,
                now,
                self.duration(motion::FLYOUT),
                Easing::DECELERATE,
            ),
        });
        self.focus = Target::Menu(row);
        ffi::invalidate(self.window);
    }

    /// row の設定の index 番目の選択肢を選ぶ
    fn choose(&mut self, row: usize, index: usize) {
        let Some(name) = self.row_name(row) else {
            return;
        };
        let value = self.guide.settings.get(&name).and_then(|setting| {
            // 選択肢の無いスイッチ(更新を自動で確認)は，オン・オフの順に並べている
            if setting.kind == SettingKind::Toggle && setting.options.is_empty() {
                return Some(json!(index == 0));
            }
            let value = &setting.options.get(index)?.value;
            // オンとオフも，カードで並べて選べる
            Some(match setting.kind {
                SettingKind::Toggle => json!(value == "true"),
                _ => json!(value),
            })
        });
        if let Some(value) = value {
            self.set(&name, value);
        }
    }

    fn toggle(&mut self, row: usize) {
        let Some(name) = self.row_name(row) else {
            return;
        };
        let on = self.is_on(&name);
        let now = self.now();
        let duration = self.duration(motion::TOGGLE);
        let (from, to) = if on { (1.0, 0.0) } else { (0.0, 1.0) };
        match self.knobs.iter_mut().find(|(known, _)| *known == row) {
            Some((_, knob)) => knob.retarget(to, now, duration, Easing::STANDARD),
            None => self
                .knobs
                .push((row, Tween::new(from, to, now, duration, Easing::STANDARD))),
        }
        self.set(&name, Value::Bool(!on));
    }

    fn open_settings(&self, place: &str) {
        let mut arguments = vec!["--page", place];
        // 見本の値で開いた画面からは，設定の画面も見本の値で開く
        if self.offline {
            arguments.push(super::OFFLINE);
        }
        super::launch_settings(&arguments);
    }

    fn press(&mut self, target: Target) {
        if self.enabled(target) {
            self.focus = target;
        } else {
            return;
        }
        match target {
            Target::Dot(index) => self.go(index),
            Target::Finish => self.finish(),
            Target::Back => self.go(self.page.saturating_sub(1)),
            Target::Next => self.advance_page(),
            Target::AddInput => self.add_input(),
            Target::Chapter(chapter) => self.go(self.guide.chapter_pages(chapter).start),
            Target::Contents => {
                if let Some(contents) = self.guide.contents() {
                    self.resume = Some(self.page);
                    self.go(contents);
                }
            }
            Target::Resume => {
                if let Some(page) = self.resume {
                    self.go(page);
                }
            }
            Target::Choice(row, index) | Target::Theme(row, index) => self.choose(row, index),
            Target::Switch(row) => self.toggle(row),
            Target::Slider(_) => {}
            Target::Menu(row) => self.open_menu(row),
            Target::MenuItem(index) => {
                if let Some(menu) = self.menu.take() {
                    self.focus = Target::Menu(menu.row);
                    self.choose(menu.row, index);
                }
            }
            Target::Edit(row) => {
                let place = self
                    .row_name(row)
                    .and_then(|name| self.guide.settings.get(&name))
                    .and_then(|setting| setting.place.clone());
                // プリセットのどれとも違う表は，設定の画面で変える
                self.open_settings(place.as_deref().unwrap_or("keys"));
            }
            Target::EditPlace => {
                if let Some(place) = &self.current_page().link {
                    self.open_settings(place);
                }
            }
            Target::Details => {
                self.details_open = !self.details_open;
                self.measure_scroll();
                if self.details_open {
                    self.reveal_focus();
                }
            }
        }
        if is_alive() {
            ffi::invalidate(self.window);
        }
    }

    fn enabled(&self, target: Target) -> bool {
        match target {
            Target::Back => self.page > 0,
            Target::Next => self.ready() || !needs_settings(self.current_page()),
            // 値を読むまでは，設定は選べない(ページは送れる)
            Target::Choice(..)
            | Target::Theme(..)
            | Target::Switch(_)
            | Target::Slider(_)
            | Target::Menu(_) => self.ready(),
            _ => true,
        }
    }

    // MARK: - キーボード

    fn arrow(&mut self, key: u16) {
        let forward = key == VK_DOWN.0 || key == VK_RIGHT.0;
        let vertical = key == VK_DOWN.0 || key == VK_UP.0;
        match self.focus {
            Target::Choice(row, _) | Target::Theme(row, _) => {
                let Some(name) = self.row_name(row) else {
                    return;
                };
                let steps = if vertical && matches!(self.focus, Target::Theme(..)) {
                    THEME_COLUMNS
                } else {
                    1
                };
                let current = match self.focus {
                    Target::Choice(_, index) | Target::Theme(_, index) => index,
                    _ => 0,
                };
                let count = self.guide.settings.get(&name).map_or(0, |setting| {
                    // 選択肢の無いスイッチは，オン・オフの 2 つを並べている(choose と同じ)
                    if setting.kind == SettingKind::Toggle && setting.options.is_empty() {
                        2
                    } else {
                        setting.options.len()
                    }
                });
                let next = if forward {
                    current + steps
                } else {
                    match current.checked_sub(steps) {
                        Some(next) => next,
                        None => return,
                    }
                };
                if next < count {
                    self.focus = match self.focus {
                        Target::Theme(..) => Target::Theme(row, next),
                        _ => Target::Choice(row, next),
                    };
                    self.choose(row, next);
                }
            }
            Target::Menu(row) | Target::Slider(row) => {
                let Some(name) = self.row_name(row) else {
                    return;
                };
                // スライダーは上でも増える
                let forward = forward != (vertical && matches!(self.focus, Target::Slider(_)));
                let next = self
                    .model
                    .as_ref()
                    .and_then(|model| self.values.stepped(model, &self.guide, &name, forward));
                if let Some(value) = next {
                    self.set(&name, value);
                }
            }
            // 選ぶものの上でなければ，左右でページを送る
            _ if !vertical => {
                if forward && self.current_page().kind != Some(PageKind::End) {
                    self.go(self.page + 1);
                } else if !forward && self.page > 0 {
                    self.go(self.page - 1);
                }
            }
            _ => {
                let now = self.now();
                let step = if forward {
                    board::ROW_HEIGHT
                } else {
                    -board::ROW_HEIGHT
                };
                self.scroll.scroll_by(step, now);
            }
        }
    }

    fn move_focus(&mut self, backward: bool) {
        let focusables = self.focusables();
        let current = focusables.iter().position(|target| {
            *target == self.focus
                || (target.group().is_some() && target.group() == self.focus.group())
        });
        if let Some(next) = crate::ui::cycle(current, focusables.len(), backward) {
            self.focus = focusables[next];
        }
    }

    fn menu_key(&mut self, key: u16) -> bool {
        let count = self
            .menu
            .as_ref()
            .and_then(|menu| self.row_name(menu.row))
            .and_then(|name| self.guide.settings.get(&name))
            .map_or(0, |setting| setting.options.len());
        let Some(menu) = &mut self.menu else {
            return false;
        };
        match key {
            key if key == VK_UP.0 => menu.highlighted = menu.highlighted.saturating_sub(1),
            key if key == VK_DOWN.0 => {
                menu.highlighted = (menu.highlighted + 1).min(count.saturating_sub(1));
            }
            key if key == VK_HOME.0 => menu.highlighted = 0,
            key if key == VK_END.0 => menu.highlighted = count.saturating_sub(1),
            key if key == VK_RETURN.0 || key == VK_SPACE.0 => {
                let index = menu.highlighted;
                self.press(Target::MenuItem(index));
            }
            key if key == VK_ESCAPE.0 || key == VK_TAB.0 || key == VK_F4.0 => self.menu = None,
            _ => return false,
        }
        true
    }

    /// 始まりか終わりの場面を見せているあいだなら，飛ばして true
    fn hurry(&mut self) -> bool {
        let now = self.now();
        let Some(show) = self
            .show
            .as_mut()
            .filter(|show| matches!(show.phase, show::Phase::Intro | show::Phase::Ending))
        else {
            return false;
        };
        show.step(now);
        show.hurry(now);
        ffi::invalidate(self.window);
        true
    }

    fn key(&mut self, key: u16) -> bool {
        self.pointed = None;
        if self.hurry() {
            return true;
        }
        if self.menu.is_some() {
            if self.menu_key(key) {
                self.show_focus();
            }
            return true;
        }
        match key {
            key if key == VK_TAB.0 => {
                let (_, shift) = ffi::modifiers();
                self.move_focus(shift);
                self.reveal_focus();
            }
            key if [VK_UP.0, VK_DOWN.0, VK_LEFT.0, VK_RIGHT.0].contains(&key) => {
                self.arrow(key);
                if !matches!(self.focus, Target::Next) {
                    self.reveal_focus();
                }
            }
            key if key == VK_F4.0 => {
                if let Target::Menu(row) = self.focus {
                    self.open_menu(row);
                }
            }
            key if key == VK_SPACE.0 || key == VK_RETURN.0 => match self.focus {
                // 選択肢の上の Enter は，既定のボタン(次へ・使用を開始)
                Target::Choice(..) | Target::Theme(..) | Target::Slider(_)
                    if key == VK_RETURN.0 =>
                {
                    self.press(Target::Next);
                }
                focus => self.press(focus),
            },
            key if key == VK_ESCAPE.0 => {
                // 閉じるボタンと同じ(基本の設定の途中なら，済んだことにはしない)
                ffi::destroy(self.window);
            }
            _ => return false,
        }
        self.show_focus();
        true
    }

    fn show_focus(&mut self) {
        if is_alive() {
            self.focus_visible = true;
            uia::focus_changed(self.window, self.focus_node());
            ffi::invalidate(self.window);
        }
    }

    // MARK: - ポインター

    fn point(&self, lparam: LPARAM) -> (f32, f32) {
        let x = (lparam.0 & 0xffff) as i16 as i32;
        let y = ((lparam.0 >> 16) & 0xffff) as i16 as i32;
        let (left, top) = self.window_origin();
        (self.theme.dip(x) - left, self.theme.dip(y) - top)
    }

    fn target_at(&self, x: f32, y: f32) -> Option<Target> {
        if let Some(menu) = &self.menu {
            if !inside(&menu.rect, x, y) {
                return None;
            }
            let index =
                ((y - menu.rect.y - size::FLYOUT_PADDING) / size::FLYOUT_ITEM_HEIGHT).floor();
            return (index >= 0.0).then_some(Target::MenuItem(index as usize));
        }
        if self.uses_scene() {
            let viewport = self
                .layout_kind()
                .filter(|layout| *layout != show::Layout::Open)
                .map(|_| self.side_layout().viewport);
            return self
                .targets()
                .into_iter()
                .filter(|(target, rect)| self.enabled(*target) && inside(rect, x, y))
                .filter(|(target, _)| {
                    !side::scrolls(*target) || viewport.is_none_or(|area| inside(&area, x, y))
                })
                .map(|(target, _)| target)
                .next();
        }
        let viewport = self.side_layout().viewport;
        self.targets()
            .into_iter()
            .filter(|(target, _)| self.enabled(*target))
            .find(|(target, rect)| {
                inside(rect, x, y) && (!side::scrolls(*target) || inside(&viewport, x, y))
            })
            .map(|(target, _)| target)
    }

    /// スライダーの x の値
    fn slider_value(&self, row: usize, x: f32) -> Option<f64> {
        let rect = self.side_target_rect(Target::Slider(row))?;
        let setting = self.guide.settings.get(&self.row_name(row)?)?;
        let thumb = size::SLIDER_THUMB_SIZE;
        let ratio = f64::from(((x - rect.x - thumb / 2.0) / (rect.width - thumb)).clamp(0.0, 1.0));
        Some(setting.snapped(setting.min + (setting.max - setting.min) * ratio))
    }

    fn mouse_move(&mut self, lparam: LPARAM) {
        let (x, y) = self.point(lparam);
        if let Some((row, _)) = self.dragging {
            self.dragging = self.slider_value(row, x).map(|value| (row, value));
            ffi::invalidate(self.window);
            return;
        }
        let hover = self.target_at(x, y);
        if let (Some(Target::MenuItem(index)), Some(menu)) = (hover, &mut self.menu) {
            menu.highlighted = index;
        }
        if hover != self.hover {
            ffi::track_leave(self.window);
            self.set_hover(hover);
        }
    }

    fn mouse_down(&mut self, lparam: LPARAM) {
        let (x, y) = self.point(lparam);
        if self.hurry() {
            return;
        }
        self.pointed = Some((x + show::WINDOW.x, y + show::WINDOW.y));
        let target = self.target_at(x, y);
        // メニューの外を押したら閉じるだけにする
        if self.menu.is_some() && target.is_none() {
            self.menu = None;
            ffi::invalidate(self.window);
            return;
        }
        self.pressed = target;
        self.focus_visible = false;
        if let Some(Target::Slider(row)) = target {
            self.focus = Target::Slider(row);
            self.dragging = self.slider_value(row, x).map(|value| (row, value));
        }
        if self.pressed.is_some() {
            ffi::capture(self.window);
        }
        ffi::invalidate(self.window);
    }

    fn drop_slider(&mut self) {
        if let Some((row, value)) = self.dragging.take() {
            if let Some(name) = self.row_name(row) {
                self.set(&name, crate::model::number(value));
            }
        }
    }

    fn mouse_up(&mut self, lparam: LPARAM) {
        let (x, y) = self.point(lparam);
        let pressed = self.pressed.take();
        ffi::release_capture();
        if self.dragging.is_some() {
            self.drop_slider();
        } else if let Some(target) = pressed.filter(|target| self.target_at(x, y) == Some(*target))
        {
            self.press(target);
        }
        if is_alive() {
            ffi::invalidate(self.window);
        }
    }

    fn wheel(&mut self, wparam: WPARAM, lparam: LPARAM) {
        if self.menu.is_some() {
            return;
        }
        let delta = ((wparam.0 >> 16) & 0xffff) as u16 as i16 as i32;
        // ホイールの位置は画面の座標
        let screen_x = (lparam.0 & 0xffff) as i16 as i32;
        let screen_y = ((lparam.0 >> 16) & 0xffff) as i16 as i32;
        let (client_x, _) = ffi::to_client(self.window, screen_x, screen_y);
        // 舞台では窓が画面の中ほどにあり，設定の面は左に来ることもあるので，面の左右の端で確かめる
        let x = self.theme.dip(client_x) - self.window_origin().0;
        let (left, right) = self.side_edges();
        if x < left || x >= right {
            return;
        }
        let now = self.now();
        self.measure_scroll();
        self.scroll
            .scroll_by(scroll::wheel_delta(delta, WHEEL_DELTA as i32), now);
        ffi::invalidate(self.window);
    }

    // MARK: - 描く

    fn hover_value(&self, target: Target, now: f64) -> f32 {
        self.hovers
            .iter()
            .find(|(candidate, _)| *candidate == target)
            .map_or(0.0, |(_, tween)| tween.value(now))
    }

    fn set_hover(&mut self, hover: Option<Target>) {
        if hover == self.hover {
            return;
        }
        let now = self.now();
        let duration = self.duration(motion::HOVER);
        for (target, to) in [(self.hover, 0.0), (hover, 1.0)] {
            let Some(target) = target else { continue };
            match self.hovers.iter_mut().find(|(known, _)| *known == target) {
                Some((_, tween)) => tween.retarget(to, now, duration, Easing::LINEAR),
                None => self
                    .hovers
                    .push((target, Tween::new(0.0, to, now, duration, Easing::LINEAR))),
            }
        }
        self.hovers.retain(|(target, tween)| {
            Some(*target) == hover || tween.running(now) || tween.value(now) > 0.0
        });
        self.hover = hover;
        ffi::invalidate(self.window);
    }

    fn state(&self, target: Target, now: f64) -> super::paint::State {
        super::paint::State {
            enabled: self.enabled(target),
            hover: if self.enabled(target) {
                self.hover_value(target, now)
            } else {
                0.0
            },
            pressed: self.pressed == Some(target),
            focus_visible: self.focus_visible && self.menu.is_none() && self.focus == target,
        }
    }

    fn background(&self) -> Color {
        Color::from(self.theme.palette.background)
    }

    /// now の画面を描く
    fn paint_window(&self, canvas: &mut dyn Canvas, now: f64) {
        self.paint_stage(canvas, now);
        self.paint_side(canvas, now);
        self.paint_menu(canvas, now);
        canvas.set_opacity(1.0);
    }

    /// 舞台と，その上のページを描く
    fn paint_show(&self, canvas: &mut dyn Canvas, show: &mut show::Theatre) {
        let area = self.stage_area();
        canvas.translate(-area.x, -area.y);
        show.paint(canvas, area);
        self.paint_notice(canvas, show, area);
        self.paint_hint(canvas, show, area);
        canvas.translate(show::WINDOW.x, show::WINDOW.y);
        self.paint_scene(canvas, show);
        canvas.translate(area.x - show::WINDOW.x, area.y - show::WINDOW.y);
    }

    fn paint(&mut self) {
        let now = self.now();
        self.advance(now);
        self.update_overlay();
        self.measure_scroll();
        let clear = if self.mica {
            self.background().with_alpha(0.0)
        } else {
            self.background()
        };
        let size = ffi::client_size(self.window);
        let dpi = self.theme.dpi;
        // 描き先は描くあいだだけ借りる(ほかの状態は描く関数が読む)
        let mut surface = std::mem::replace(&mut self.surface, Surface::new(self.window));
        let previews = [self.stage.pixels()];
        let mut show = self.show.take();
        if let Some(show) = &mut show {
            show.step(now);
        }
        let clear = show.as_ref().map_or(clear, show::Theatre::backdrop);
        let _ = surface.draw_layers(&self.graphics, size, dpi, clear, &previews, |canvas| {
            match &mut show {
                Some(show) => self.paint_show(canvas, show),
                None => self.paint_window(canvas, now),
            }
        });
        self.surface = surface;
        // 案内だけになったら，そのほかの所は後ろのアプリに返す(押しても打っても，ウィザードが受け取らない)
        if let Some(show) = show.as_ref().filter(|show| show.shows_hint_only()) {
            if !self.is_hint {
                self.is_hint = true;
                let (area, card) = (self.stage_area(), scene::hint_rect(show, self.stage_area()));
                // にじむ影の分も残す
                let margin = board::PADDING * 2.0;
                let place = Rect::new(
                    card.x - area.x - margin,
                    card.y - area.y - margin,
                    card.width + margin * 2.0,
                    card.height + margin * 2.0,
                );
                ffi::keep_only(
                    self.window,
                    [place.x, place.y, place.width, place.height].map(|value| self.theme.px(value)),
                );
            }
        }
        let closed = show
            .as_ref()
            .is_some_and(|show| show.phase == show::Phase::Closed);
        self.show = show;
        if closed {
            ffi::post(self.window, WM_CLOSE_NOW, 0, 0);
            return;
        }
        self.schedule(now);
    }

    /// 次に描く時を決める．動いているあいだは画面の更新に合わせ，止まっているコマでは次のコマまで時計で待つ
    fn schedule(&self, now: f64) {
        let tweens = self.fade.running(now)
            || self.knobs.iter().any(|(_, knob)| knob.running(now))
            || self.hovers.iter().any(|(_, hover)| hover.running(now))
            || self
                .menu
                .as_ref()
                .is_some_and(|menu| menu.opened.running(now))
            || self.scroll.animating(now)
            || self.stage_moves(now)
            || self.show.as_ref().is_some_and(show::Theatre::lively)
            // 準備中というだけでは描き直さない．見える輪が回っているあいだだけ
            || self.shows_loading();
        if tweens {
            ffi::wait_for_compositor();
            ffi::invalidate(self.window);
            return;
        }
        // 実演の次のフレームか，スクロールバーを消し始めるときまで描き直さない
        let frame = self
            .plays()
            .then(|| self.frame_length() - (now - self.frame_started))
            .filter(|remaining| *remaining > 0.0);
        // 舞台の予定(打つキー・次の場面)と，光の面のゆっくりした流れ
        let drift = self
            .show
            .as_ref()
            .filter(|show| !show.calm())
            .map(|show| show.rest().map_or(DRIFT, |rest| rest.min(DRIFT)));
        let wait = [frame, self.scroll.bar_rest(now), drift]
            .into_iter()
            .flatten()
            .reduce(f64::min);
        if let Some(wait) = wait {
            ffi::set_timer(self.window, DEMO_TIMER, wait.ceil().max(1.0) as u32);
        }
    }
}

/// 変更をまとめて書く．変えるものが無ければ何もしない
fn write(model: &mut Model, changes: &[(String, Value)]) -> bool {
    let changes: Vec<(&str, Value)> = changes
        .iter()
        .map(|(path, value)| (path.as_str(), value.clone()))
        .collect();
    changes.is_empty() || model.set_all(&changes).is_ok()
}

fn low_word(value: usize) -> u32 {
    (value & 0xffff) as u32
}

fn high_word(value: usize) -> u32 {
    ((value >> 16) & 0xffff) as u32
}

extern "system" fn procedure(
    window: HWND,
    message: u32,
    wparam: WPARAM,
    lparam: LPARAM,
) -> LRESULT {
    let handled = std::panic::catch_unwind(|| handle(window, message, wparam, lparam));
    match handled {
        Ok(Some(result)) => result,
        _ => ffi::default_procedure(window, message, wparam, lparam),
    }
}

fn handle(window: HWND, message: u32, wparam: WPARAM, lparam: LPARAM) -> Option<LRESULT> {
    match message {
        WM_ERASEBKGND => Some(LRESULT(1)),
        WM_PAINT => {
            // 描く前に済んだことにする(描く中で頼んだ次のフレームを打ち消さない)
            ffi::validate(window);
            with_wizard(Wizard::paint);
            Some(LRESULT(0))
        }
        WM_LOADED => {
            with_wizard(Wizard::finish_loading);
            Some(LRESULT(0))
        }
        WM_CLOSE_NOW => {
            ffi::destroy(window);
            Some(LRESULT(0))
        }
        // 舞台は画面いっぱいに広がったあとの大きさで描き直す
        WM_SIZE => {
            with_wizard(|wizard| {
                if wizard.show.is_some() {
                    wizard.fit_window();
                    ffi::invalidate(window);
                }
            });
            None
        }
        WM_TIMER if wparam.0 == DEMO_TIMER => {
            ffi::kill_timer(window, DEMO_TIMER);
            ffi::invalidate(window);
            Some(LRESULT(0))
        }
        WM_MOUSEMOVE => {
            with_wizard(|wizard| wizard.mouse_move(lparam));
            Some(LRESULT(0))
        }
        WM_MOUSELEAVE => {
            with_wizard(|wizard| wizard.set_hover(None));
            Some(LRESULT(0))
        }
        WM_LBUTTONDOWN => {
            with_wizard(|wizard| wizard.mouse_down(lparam));
            Some(LRESULT(0))
        }
        WM_LBUTTONUP => {
            with_wizard(|wizard| wizard.mouse_up(lparam));
            Some(LRESULT(0))
        }
        WM_MOUSEWHEEL => {
            with_wizard(|wizard| wizard.wheel(wparam, lparam));
            Some(LRESULT(0))
        }
        WM_CAPTURECHANGED => {
            with_wizard(|wizard| {
                wizard.pressed = None;
                wizard.drop_slider();
            });
            None
        }
        WM_KEYDOWN => {
            let key = low_word(wparam.0) as u16;
            with_wizard(|wizard| wizard.key(key))
                .unwrap_or(false)
                .then_some(LRESULT(0))
        }
        WM_SETTINGCHANGE | WM_SYSCOLORCHANGE | WM_THEMECHANGED => {
            with_wizard(|wizard| {
                wizard.reload_theme(wizard.theme.dpi);
                // タスクバーや画面の大きさ，拡大率が変わったときも，収まる大きさにして，はみ出していれば戻す
                wizard.fit_window();
                wizard.keep_inside();
            });
            None
        }
        WM_DPICHANGED => {
            let dpi = high_word(wparam.0);
            with_wizard(|wizard| wizard.reload_theme(dpi));
            if let Some((x, y, width, height)) = ffi::suggested_rect(lparam) {
                ffi::place(window, x, y, width, height);
            }
            with_wizard(|wizard| {
                wizard.fit_window();
                wizard.keep_inside();
            });
            Some(LRESULT(0))
        }
        WM_GETOBJECT => uia::get_object(window, wparam, lparam),
        // 右上の「閉じる」でも，日本語を打てない人には一度だけ案内する
        WM_CLOSE if with_wizard(Wizard::guides_input) == Some(true) => Some(LRESULT(1)),
        WM_DESTROY => {
            WIZARD_ALIVE.with(|alive| alive.set(false));
            uia::disconnect(window);
            ffi::kill_timer(window, DEMO_TIMER);
            // 借りている途中(ボタンで閉じた)なら，手続きを返したあとに片付ける
            WIZARD.with(|cell| {
                if let Ok(mut wizard) = cell.try_borrow_mut() {
                    wizard.take();
                }
            });
            ffi::quit();
            Some(LRESULT(0))
        }
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn 準備中でも設定に関わらないページは送れる() {
        let guide = Guide::load().unwrap();
        let page = |id: &str| &guide.pages[guide.page_index(id).unwrap()];
        for id in ["welcome", "switch", "live", "ai"] {
            assert!(needs_settings(page(id)), "{id}");
        }
        for id in ["ready", "undo", "segment", "end"] {
            assert!(!needs_settings(page(id)), "{id}");
        }
    }
}
