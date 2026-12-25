#![allow(unsafe_code)]

// OS のウィンドウと描く層は OS ごとのモジュール(Windows は Direct2D と Win32，Linux は cairo と GTK 3)に置き，同じ名前と同じ関数で差し替える．
// このモジュールに書く，候補の指示の扱い・配置・アニメーションは OS によらない
#[cfg(all(test, windows))]
mod bench;
#[cfg(windows)]
pub mod fonts;
#[cfg(target_os = "linux")]
#[path = "linux/fonts.rs"]
pub mod fonts;
mod hold;
#[cfg(windows)]
pub(crate) mod link;
#[cfg(target_os = "linux")]
#[path = "linux/link.rs"]
pub(crate) mod link;
mod placement;
#[cfg(all(debug_assertions, windows))]
mod png;
#[cfg(all(debug_assertions, target_os = "linux"))]
#[path = "linux/png.rs"]
mod png;
#[cfg(windows)]
pub mod preview;
#[cfg(target_os = "linux")]
#[path = "linux/preview.rs"]
pub mod preview;
mod preview_plan;
#[cfg(windows)]
pub(crate) mod render;
#[cfg(target_os = "linux")]
#[path = "linux/render.rs"]
pub(crate) mod render;
pub(crate) mod shrink;
#[cfg(debug_assertions)]
mod snapshot;
pub(crate) mod steady;
pub(crate) mod system;
#[cfg(windows)]
mod window;
#[cfg(target_os = "linux")]
#[path = "linux/window.rs"]
mod window;

use crate::announce::{self, Announcer};
use crate::motion;
use crate::scene::{self, Look, Scene, Surround};
use crate::strings;
use crate::theme::ResolvedTheme;
use ipc::framing::read_message;
use ipc::{Presentation, Rect, RequestBody, UiCommand, PROTOCOL_VERSION};
use render::Renderer;
use std::cell::RefCell;
use std::collections::VecDeque;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use window::{Timer, Window};

const RECONNECT_INTERVAL: Duration = Duration::from_secs(1);
const ANCHOR_GAP: i32 = 2;
/// フェードの 1 フレームの長さ(60 フレーム毎秒)
pub(crate) const FRAME_MILLISECONDS: u32 = 16;

type Inbox = Arc<Mutex<VecDeque<UiCommand>>>;

enum Content {
    Hidden,
    Candidates(Box<ipc::CandidateList>),
    /// 一覧と分岐図は大きいので箱に入れる
    BranchMap(Box<ipc::BranchMap>),
    Note(ipc::Note),
    /// モード表示の文字
    Mode(String),
}

/// 動いているフェード
#[derive(Clone, Copy)]
enum Fade {
    None,
    /// 出し始めに，第 1 候補と選んでいる候補のほかを濃くしていく
    Rest(Instant),
    /// モード表示を消していく
    ModeOut(Instant),
}

struct App {
    renderer: Renderer,
    /// 背景を色で塗るウィンドウと，すりガラスの背景のウィンドウ(OS が影を付ける)
    plain: Window,
    glass: Window,
    /// 続く語句の予測のウィンドウ(色で塗るウィンドウとすりガラスのウィンドウ)．候補のウィンドウとは別に，組み立て中の文字の右に出す．押しても受けない
    prediction_plain: Window,
    prediction_glass: Window,
    /// 出している予測．候補のウィンドウを消しても消さず，showPrediction で出し入れする
    prediction: Option<ipc::Prediction>,
    /// 予測のウィンドウを置く基準(組み立て中の文字全体の位置)
    prediction_anchor: Option<Rect>,
    prediction_on_glass: bool,
    prediction_scene: Option<Scene>,
    /// 予測が変わった(次に描いたときに読み上げる)
    prediction_changed: bool,
    /// 入力中の読みのウィンドウ(R-31．色で塗るウィンドウとすりガラスのウィンドウ)．組み立て中の文字の行の上に，ほかのウィンドウに重ねずに出す．押しても受けない
    reading_plain: Window,
    reading_glass: Window,
    /// 出している読み．候補のウィンドウを消しても消さず，showReading で出し入れする
    reading: Option<String>,
    /// 読みのウィンドウを置く基準(組み立て中の文字全体の位置)
    reading_anchor: Option<Rect>,
    reading_on_glass: bool,
    /// 読みのウィンドウに出している場面．消している途中(濃さを薄くしているあいだ)は，消す前の場面を持つ
    reading_scene: Option<Scene>,
    /// 読みのウィンドウの濃さと，出す・消す途中の動き
    reading_opacity: f32,
    reading_fade: Option<motion::Fade>,
    backdrop: bool,
    inbox: Inbox,
    presentation: Presentation,
    content: Content,
    anchor: Option<Rect>,
    /// 描いているウィンドウが glass か
    on_glass: bool,
    /// 押した候補をエンジンに知らせる接続．初めて押したときにつなぐ
    engine: Option<link::EngineClient>,
    /// エンジンに最後に知らせた，分岐図の候補と先の枝を左へ出しているか(BranchLayout)
    reported_mirrored: bool,
    /// 押し続けて出すキーの案内と，修飾キーを読む時計が動いているか
    hint_hold: hold::HintHold,
    /// 分岐図で同じ文節を選んでいるあいだの，ウィンドウの位置と幅
    steady: steady::Steady,
    /// 分岐図の枝が小さくなったときに，大きいほうの大きさと位置を保つ覚え書き(R-17)
    shrink: shrink::Shrink,
    hold_polling: bool,
    /// 前のフレームで案内を濃くしている途中だったか
    hint_fading: bool,
    scene: Option<Scene>,
    theme: Option<ResolvedTheme>,
    rest_opacity: f32,
    opacity: f32,
    fade: Fade,
    announcer: Announcer,
    /// 出しているウィンドウの大きさ(影の分を含む)と，大きさが変わる途中の動き
    shown_size: Option<(f32, f32)>,
    /// 候補のウィンドウに最後に描いた場面と濃さと拡大率．同じものを描き直さない(描くたびに画面が差し替わり，ちらつくため)．
    /// 拡大率の違う画面へ移ったときは同じ場面でも描き直す
    drawn: Option<(Scene, f32, f32)>,
    /// 語の意味の吹き出しに最後に描いた場面と濃さと拡大率
    bubble_drawn: Option<(Scene, f32, f32)>,
    /// 最後に描き直した OS の設定の世代(ライト・ダークなどの変化を受けて描き直したか)
    settings_generation: u64,
    resize: Option<motion::Resize>,
    /// あとから届いた中身を重ねて変えている途中の，前の中身と始めた時刻
    crossfade: Option<(Scene, Instant)>,
    /// 選んでいるものが同じまま中身が変わった(次の refresh で重ねて変える)
    arrived: bool,
    /// 語の意味の吹き出しのウィンドウ(候補のウィンドウの横に出す．背景は自分で塗り，押しても受けない)
    bubble: Window,
    bubble_scene: Option<Scene>,
    /// 吹き出しの本体を置いた位置(論理ピクセル)と，選んでいる候補が変わって付いて動いている途中の動き
    bubble_at: Option<(f32, f32)>,
    /// 吹き出しを置いたときの候補のウィンドウの本体の左上(画面のピクセル)と拡大率．ウィンドウを置き直したかを見分ける
    bubble_anchor: Option<(i32, i32, f32)>,
    bubble_glide: Option<motion::Resize>,
    /// 読んだ OS の外観とアニメーション効果の設定
    system: system::SystemCache,
}

thread_local! {
    static APP: RefCell<Option<App>> = const { RefCell::new(None) };
}

pub fn run() {
    #[cfg(debug_assertions)]
    if snapshot::run_if_requested() {
        return;
    }
    let Some(_instance) = window::single_instance() else {
        return;
    };
    // Linux はウィンドウを作る前に GTK を使えるようにする(X11 の画面が無ければ終わる)
    #[cfg(target_os = "linux")]
    if !window::start() {
        return;
    }
    window::make_dpi_aware();
    window::set_callbacks(on_inbox, on_timer, on_paint, on_click, on_settings_changed);
    let (
        Ok(plain),
        Ok(glass),
        Ok(prediction_plain),
        Ok(prediction_glass),
        Ok(bubble),
        Ok(reading_plain),
        Ok(reading_glass),
    ) = (
        Window::create(window::class::CANDIDATE, false),
        Window::create(window::class::CANDIDATE_GLASS, true),
        Window::create(window::class::PREDICTION, false),
        Window::create(window::class::PREDICTION_GLASS, true),
        Window::create(window::class::MEANING, false),
        Window::create(window::class::READING, false),
        Window::create(window::class::READING_GLASS, true),
    )
    else {
        return;
    };
    // 予測のウィンドウ・吹き出し・読みのウィンドウを押した位置を，候補のウィンドウを押したものと取り違えないよう，押しても受けない
    prediction_plain.pass_clicks_through();
    prediction_glass.pass_clicks_through();
    bubble.pass_clicks_through();
    reading_plain.pass_clicks_through();
    reading_glass.pass_clicks_through();
    let Ok(renderer) = Renderer::new() else {
        return;
    };
    let backdrop = glass.supports_backdrop();
    let inbox: Inbox = Arc::new(Mutex::new(VecDeque::new()));
    let presentation = Presentation {
        theme: String::new(),
        font_size: f64::from(tokens::size::candidate::FONT_SIZE),
        mode_indicator_milliseconds: tokens::motion::mode_indicator::VISIBLE as u32,
        custom_theme: None,
        branch_shrink_delay_milliseconds: None,
    };
    let notifier = plain.notifier();
    let reader_inbox = inbox.clone();
    let spawned = std::thread::Builder::new()
        .name("hajime-candidate-ui-reader".into())
        .spawn(move || read_commands(&reader_inbox, &notifier));
    if spawned.is_err() {
        return;
    }
    APP.with(|app| {
        *app.borrow_mut() = Some(App {
            renderer,
            plain,
            glass,
            prediction_plain,
            prediction_glass,
            prediction: None,
            prediction_anchor: None,
            prediction_on_glass: false,
            prediction_scene: None,
            prediction_changed: false,
            reading_plain,
            reading_glass,
            reading: None,
            reading_anchor: None,
            reading_on_glass: false,
            reading_scene: None,
            reading_opacity: 1.0,
            reading_fade: None,
            backdrop,
            inbox,
            presentation,
            content: Content::Hidden,
            anchor: None,
            on_glass: false,
            engine: None,
            reported_mirrored: false,
            hint_hold: hold::HintHold::default(),
            steady: steady::Steady::default(),
            shrink: shrink::Shrink::default(),
            hold_polling: false,
            hint_fading: false,
            scene: None,
            theme: None,
            rest_opacity: 1.0,
            opacity: 1.0,
            fade: Fade::None,
            announcer: Announcer::default(),
            shown_size: None,
            drawn: None,
            bubble_drawn: None,
            settings_generation: system::settings_generation(),
            resize: None,
            crossfade: None,
            arrived: false,
            bubble,
            bubble_scene: None,
            bubble_at: None,
            bubble_anchor: None,
            bubble_glide: None,
            system: system::SystemCache::default(),
        })
    });
    window::run_message_loop();
}

fn read_commands(inbox: &Inbox, notifier: &window::Notifier) {
    loop {
        if let Some(mut pipe) = link::commands() {
            while let Ok(command) = read_message::<_, UiCommand>(&mut pipe) {
                if let Ok(mut queue) = inbox.lock() {
                    queue.push_back(command);
                }
                notifier.notify();
            }
            if let Ok(mut queue) = inbox.lock() {
                queue.push_back(UiCommand::Hide);
                // パレットを出したセッションはもう無く，閉じる指示も届かないので消す
                queue.push_back(UiCommand::HidePalette);
                // エンジンが切れたら予測も消す(予測のウィンドウは Hide では消えない)
                queue.push_back(UiCommand::ShowPrediction {
                    prediction: None,
                    anchor: None,
                });
                // 読みのウィンドウも Hide では消えない
                queue.push_back(UiCommand::ShowReading {
                    reading: None,
                    anchor: None,
                });
            }
            notifier.notify();
        }
        std::thread::sleep(RECONNECT_INTERVAL);
    }
}

fn with_app(action: impl FnOnce(&mut App)) {
    APP.with(|app| {
        if let Ok(mut app) = app.try_borrow_mut() {
            if let Some(app) = app.as_mut() {
                action(app);
            }
        }
    });
}

fn on_inbox() {
    with_app(App::drain);
}

fn on_settings_changed() {
    with_app(App::settings_changed);
}

fn on_paint() {
    with_app(App::repaint);
}

fn on_click(x: i32, y: i32) {
    with_app(|app| app.click(x, y));
}

fn on_timer(timer: Timer) {
    with_app(|app| match timer {
        Timer::Mode => app.mode_elapsed(),
        Timer::Fade => app.step_fade(),
        Timer::Motion => app.step_motion(),
        Timer::Hold => app.step_hold(),
        Timer::Reading => app.step_reading(),
        Timer::Shrink => app.step_shrink(),
    });
}

impl App {
    /// 候補のウィンドウを押した．押した候補をエンジンに知らせ，エンジンは入力先のセッションの次の wake でキーで選んだのと同じに処理する
    fn click(&mut self, x: i32, y: i32) {
        let Some(scene) = &self.scene else { return };
        let scale = self.window().scale();
        let Some(target) = scene.target_at(x as f32 / scale, y as f32 / scale) else {
            return;
        };
        self.send(RequestBody::ChooseCandidate { target });
    }

    /// エンジンに知らせる．初めて知らせるときにつなぐ
    fn send(&mut self, body: RequestBody) {
        if self.engine.is_none() {
            self.engine = link::engine();
        }
        if let Some(engine) = &self.engine {
            let _ = engine.send(body);
        }
    }

    /// 分岐図の候補と先の枝を左へ出しているかが変わったら，エンジンに知らせる(矢印キーを表示の向きに効かせるため．
    /// エンジンは次のキーから InputSession.branchMirrored に入れる)
    fn report_layout(&mut self) {
        let mirrored = matches!(self.content, Content::BranchMap(_))
            && self.scene.as_ref().is_some_and(|scene| scene.mirrored);
        if mirrored != self.reported_mirrored {
            self.reported_mirrored = mirrored;
            self.send(RequestBody::BranchLayout { mirrored });
        }
    }

    fn drain(&mut self) {
        let commands: Vec<UiCommand> = match self.inbox.lock() {
            Ok(mut queue) => queue.drain(..).collect(),
            Err(_) => return,
        };
        // 入力位置が変わらない Move(入力欄に書くたびに届く)だけなら描き直さない
        let mut changed = false;
        for command in commands {
            if self.repeats(&command) {
                continue;
            }
            changed = true;
            self.apply(command);
        }
        if changed {
            self.refresh();
        }
        // 起こしのたびに，出しているウィンドウを最前面に付け直す(あとから出た別のアプリの最前面のウィンドウの下にもぐらないように)．
        // 位置・大きさ・中身は変えず，描き直さない
        self.raise_windows();
    }

    /// 出しているウィンドウを最前面に付け直す．候補のウィンドウ・予測のウィンドウ・吹き出し・読みのウィンドウの順(吹き出しを候補のウィンドウの上に)
    fn raise_windows(&self) {
        self.window().raise();
        self.prediction_window().raise();
        self.bubble.raise();
        self.reading_window().raise();
    }

    /// OS の外観(ライト・ダーク・アクセントカラー・ハイコントラスト)が変わった．次のキーを待たずに今の外観で描き直す．
    /// ウィンドウごとに同じ知らせが届くので，同じ世代では 1 回だけ描き直す(同じ場面は描かないので，重ねて呼んでもちらつかない)
    fn settings_changed(&mut self) {
        let generation = system::settings_generation();
        if generation == self.settings_generation {
            return;
        }
        self.settings_generation = generation;
        if self.scene.is_some() || self.prediction_scene.is_some() || self.reading_scene.is_some() {
            self.refresh();
        }
    }

    /// 今の状態を変えない指示か(入力位置も組み立て中の文字の位置も前と同じ Move)
    fn repeats(&self, command: &UiCommand) -> bool {
        match command {
            UiCommand::Move {
                anchor,
                composition,
            } => {
                let composition = Some(composition.as_ref().unwrap_or(anchor));
                self.anchor.as_ref() == Some(anchor)
                    && self.prediction_anchor.as_ref() == composition
                    && self.reading_anchor.as_ref() == composition
            }
            _ => false,
        }
    }

    fn apply(&mut self, command: UiCommand) {
        let was_list = matches!(self.content, Content::Candidates(_) | Content::BranchMap(_));
        match command {
            UiCommand::Hello { protocol_version } => {
                if protocol_version != PROTOCOL_VERSION {
                    self.content = Content::Hidden;
                }
            }
            UiCommand::SetPresentation { presentation } => self.presentation = presentation,
            UiCommand::ShowCandidates { list, anchor } => {
                self.arrived = matches!(&self.content, Content::Candidates(shown) if motion::arrived_list(shown, &list));
                self.content = Content::Candidates(Box::new(list));
                self.anchor = anchor.or(self.anchor.take());
            }
            UiCommand::ShowBranchMap { map, anchor } => {
                // 修飾キーを押しているあいだに分岐図が変わったら，ほかのキーと組み合わせて押した(⇧→ など)．離すまで案内は出さない
                if !matches!(&self.content, Content::BranchMap(shown) if **shown == map) {
                    self.hint_hold.other_key();
                }
                self.arrived = false;
                // 操作があった．小さくなった枝を縮める待ち時間を数え直す(変換を始め直したときは，保った大きさを捨てる)
                self.shrink.arrived(map.conversion_id, Instant::now());
                // 同じ文節を選んでいるあいだは，候補を移ってもウィンドウの位置を取り替えない
                self.steady.show(&map);
                self.content = Content::BranchMap(Box::new(map));
                self.anchor = anchor
                    .map(|anchor| self.steady.anchor(anchor))
                    .or(self.anchor.take());
            }
            UiCommand::ShowNote { note, anchor } => {
                self.content = Content::Note(note);
                self.anchor = anchor.or(self.anchor.take());
            }
            UiCommand::ShowPrediction { prediction, anchor } => {
                self.prediction_changed = prediction.is_some() && prediction != self.prediction;
                self.prediction = prediction;
                self.prediction_anchor = anchor.or(self.prediction_anchor.take());
            }
            UiCommand::ShowReading { reading, anchor } => {
                // 出し始めと消し始めだけ濃さを動かす．読みが変わるだけ(打つたび)なら動かさない
                if reading.is_some() != self.reading.is_some() {
                    self.start_reading_fade(reading.is_some());
                }
                self.reading = reading;
                self.reading_anchor = anchor.or(self.reading_anchor.take());
            }
            UiCommand::ShowMode {
                mode,
                anchor,
                label,
            } => {
                self.content =
                    Content::Mode(label.unwrap_or_else(|| strings::mode(mode).to_string()));
                self.anchor = anchor.or(self.anchor.take());
                self.opacity = 1.0;
                self.fade = Fade::None;
                self.window().stop_timer(Timer::Fade);
                self.window()
                    .start_timer(Timer::Mode, self.presentation.mode_indicator_milliseconds);
            }
            UiCommand::ShowHandwriting {
                anchor,
                recognition_delay_milliseconds,
                recognition_timeout_milliseconds,
            } => {
                // 手書きのウィンドウはすりガラスにしない(書く欄の背景が透けないように)．枠は OS のライトとダークに合わせる
                let look = self.system.look(false);
                let theme = ResolvedTheme::resolve(
                    &self.presentation.theme,
                    self.presentation.custom_theme.as_ref(),
                    &look,
                );
                crate::handwriting::ffi::show(
                    anchor.or(self.anchor.clone()),
                    recognition_delay_milliseconds,
                    recognition_timeout_milliseconds,
                    theme,
                    look.dark,
                );
            }
            UiCommand::HideHandwriting => crate::handwriting::ffi::hide(),
            UiCommand::ShowPalette { panel, anchor } => {
                // パレット(R-26)は別のウィンドウに出す(候補・案内・モード表示に置き換わらないように)．すりガラスにはしない
                let theme = ResolvedTheme::resolve(
                    &self.presentation.theme,
                    self.presentation.custom_theme.as_ref(),
                    &self.system.look(false),
                );
                crate::palette::ffi::show(panel, anchor.or(self.anchor.clone()), theme, ANCHOR_GAP);
            }
            UiCommand::HidePalette => crate::palette::ffi::hide(),
            UiCommand::Move {
                anchor,
                composition,
            } => {
                // 予測のウィンドウは組み立て中の文字全体の右に，読みのウィンドウは上に置く．全体の位置を知らせない DLL では候補のウィンドウと同じ基準にする
                let composition = composition.unwrap_or_else(|| anchor.clone());
                self.reading_anchor = Some(composition.clone());
                self.prediction_anchor = Some(composition);
                self.anchor = Some(self.steady.anchor(anchor));
            }
            // 候補ウィンドウと同じ画像を手元側が描くセッション(Linux の Wayland の入力位置のウィンドウ)の中身を，代わりに読み上げる
            UiCommand::Announce { text } => {
                if system::screen_reader() {
                    self.window().announce(&text);
                }
            }
            // 候補と知らせを消す．モード表示は残し，出しておく時間が過ぎたら消す(macOS と同じくタグは別に扱う．
            // 同じアプリの中で欄を移ったときや，前のアプリの遅れた deactivate でタグが消えないように)
            UiCommand::Hide => {
                if !matches!(self.content, Content::Mode(_)) {
                    self.content = Content::Hidden;
                }
            }
        }
        if !matches!(self.content, Content::BranchMap(_)) {
            self.steady.reset();
        }
        // モード表示を消している途中にほかの中身が来たら，その濃さを引き継がない(薄いまま出て，消し終えたときに中身ごと消えるため)
        if !matches!(self.content, Content::Mode(_)) && matches!(self.fade, Fade::ModeOut(_)) {
            self.opacity = 1.0;
            self.fade = Fade::None;
            self.window().stop_timer(Timer::Fade);
        }
        let is_list = matches!(self.content, Content::Candidates(_) | Content::BranchMap(_));
        // 分岐図は出した瞬間から濃く出す(キーで起きる変化はその瞬間に終える．macOS #566 と同じ)
        if is_list && !was_list && !matches!(self.content, Content::BranchMap(_)) {
            self.start_rest_fade();
        } else if matches!(self.content, Content::BranchMap(_))
            && matches!(self.fade, Fade::Rest(_))
        {
            self.rest_opacity = 1.0;
            self.fade = Fade::None;
        }
    }

    fn window(&self) -> &Window {
        if self.on_glass {
            &self.glass
        } else {
            &self.plain
        }
    }

    /// 候補を出した瞬間は，第 1 候補と選んでいる候補だけを濃く描き，残りを位置を変えずに濃くしていく．
    /// アニメーション効果がオフなら最初から濃く出す
    fn start_rest_fade(&mut self) {
        if self.system.reduce_motion() {
            self.rest_opacity = 1.0;
            self.fade = Fade::None;
            return;
        }
        self.rest_opacity = 0.0;
        self.fade = Fade::Rest(Instant::now());
        self.window().start_timer(Timer::Fade, FRAME_MILLISECONDS);
    }

    /// モード表示を出しておく時間が過ぎた．フェードして消す
    fn mode_elapsed(&mut self) {
        self.window().stop_timer(Timer::Mode);
        if !matches!(self.content, Content::Mode(_)) {
            return;
        }
        if self.system.reduce_motion() {
            self.content = Content::Hidden;
            self.refresh();
            return;
        }
        self.fade = Fade::ModeOut(Instant::now());
        self.window().start_timer(Timer::Fade, FRAME_MILLISECONDS);
    }

    fn step_fade(&mut self) {
        let progress =
            |start: Instant, total: f32| (start.elapsed().as_secs_f32() * 1000.0 / total).min(1.0);
        match self.fade {
            Fade::None => self.window().stop_timer(Timer::Fade),
            Fade::Rest(start) => {
                self.rest_opacity = progress(start, tokens::motion::candidate_rest::FADE_IN);
                if self.rest_opacity >= 1.0 {
                    self.fade = Fade::None;
                }
                self.refresh();
            }
            Fade::ModeOut(start) => {
                let done = progress(start, tokens::motion::mode_indicator::FADE);
                // ease-out で薄くする
                self.opacity = (1.0 - done).powi(2);
                if done >= 1.0 {
                    self.fade = Fade::None;
                    self.opacity = 1.0;
                    self.content = Content::Hidden;
                    self.refresh();
                } else {
                    self.repaint();
                }
            }
        }
        if matches!(self.fade, Fade::None) {
            self.window().stop_timer(Timer::Fade);
        }
    }

    /// ウィンドウの大きさの動きと重ね変わりの 1 フレーム．どちらも終わったら時計を止める
    fn step_motion(&mut self) {
        if self.resize.is_none()
            && self.crossfade.is_none()
            && self.bubble_glide.is_none()
            && !self.shrink.is_gliding()
        {
            self.window().stop_timer(Timer::Motion);
            return;
        }
        self.refresh();
    }

    /// 小さくなった枝を保っていた時間が過ぎた．縮め始める(R-17)
    fn step_shrink(&mut self) {
        self.window().stop_timer(Timer::Shrink);
        self.refresh();
    }

    /// 分岐図の枝が小さくなったときの待ち時間(設定の branchShrinkDelay．届いていなければ 0 で，すぐ縮める)
    fn shrink_delay(&self) -> std::time::Duration {
        std::time::Duration::from_millis(u64::from(
            self.presentation
                .branch_shrink_delay_milliseconds
                .unwrap_or(0),
        ))
    }

    /// 分岐図の窓の大きさと幹の位置の下限(小さくなった枝を保つ分)．分岐図でなければ何もせず，覚えを捨てる
    fn shrink_floor(&mut self, style: &mut Look, measure: &render::TextMeasure, now: Instant) {
        let Content::BranchMap(map) = &self.content else {
            self.shrink.reset();
            self.window().stop_timer(Timer::Shrink);
            return;
        };
        let delay = self.shrink_delay();
        let animates = !self.system.reduce_motion();
        // 同じ文節を選んでいるあいだの幅の下限は，保つ分を含めずに覚える
        let (wake, natural_width) = self.shrink.apply(map, style, measure, now, delay, animates);
        self.steady.shown(natural_width);
        match wake {
            shrink::Wake::Frame => self.window().start_timer(Timer::Motion, FRAME_MILLISECONDS),
            shrink::Wake::After(wait) => {
                let milliseconds = u32::try_from(wait.as_millis()).unwrap_or(u32::MAX);
                self.window().start_timer(Timer::Shrink, milliseconds);
            }
            shrink::Wake::None => self.window().stop_timer(Timer::Shrink),
        }
    }

    /// ウィンドウの大きさの動き．出ているウィンドウの大きさが変わったら，前の大きさ(動いている途中ならその大きさ)から新しい大きさへ動かす．
    /// 返すのは今描く大きさ(動いていなければ None)
    fn moving_size(&mut self, natural: (f32, f32), now: Instant) -> Option<(f32, f32)> {
        let animates = self.scene.is_some() && !self.system.reduce_motion();
        if !animates {
            self.resize = None;
            return None;
        }
        if let Some(shown) = self.shown_size {
            if self.resize.map(|resize| resize.to) != Some(natural) && shown != natural {
                let from = self.resize.map_or(shown, |resize| resize.size_at(now));
                self.resize = Some(motion::Resize {
                    from,
                    to: natural,
                    start: now,
                });
            }
        }
        let resize = self.resize?;
        if resize.is_done(now) {
            self.resize = None;
            return None;
        }
        Some(resize.size_at(now))
    }

    fn repaint(&mut self) {
        let Some(theme) = self.theme.clone() else {
            return;
        };
        let Ok(measure) = self
            .renderer
            .measure(&theme, self.presentation.font_size as f32)
        else {
            return;
        };
        if let Some(scene) = self.scene.clone() {
            let opacity = self.opacity;
            let window = if self.on_glass {
                &mut self.glass
            } else {
                &mut self.plain
            };
            let scale = window.scale();
            let painted = window.draw(&self.renderer, &scene, &measure, opacity);
            // 薄くしているあいだなどに描いたものも覚え，次に同じものだけを描き直さないようにする
            self.drawn = painted.is_ok().then_some((scene, opacity, scale));
        }
        if let Some(scene) = self.prediction_scene.clone() {
            let window = if self.prediction_on_glass {
                &mut self.prediction_glass
            } else {
                &mut self.prediction_plain
            };
            let _ = window.draw(&self.renderer, &scene, &measure, 1.0);
        }
        if let Some(scene) = self.bubble_scene.clone() {
            let opacity = self.opacity;
            let scale = self.bubble.scale();
            let painted = self.bubble.draw(&self.renderer, &scene, &measure, opacity);
            self.bubble_drawn = painted.is_ok().then_some((scene, opacity, scale));
        }
        if let Some(scene) = self.reading_scene.clone() {
            let opacity = self.reading_opacity;
            let window = if self.reading_on_glass {
                &mut self.reading_glass
            } else {
                &mut self.reading_plain
            };
            let _ = window.draw(&self.renderer, &scene, &measure, opacity);
        }
    }

    fn reading_window(&self) -> &Window {
        if self.reading_on_glass {
            &self.reading_glass
        } else {
            &self.reading_plain
        }
    }

    /// 読みのウィンドウを出し始める(appearing)・消し始める．今の濃さから動かす(出している途中で消すときも飛ばない)．
    /// アニメーション効果がオフなら，すぐ切り替える．時計は色で塗る候補のウィンドウに持たせる(隠れていても動く)
    fn start_reading_fade(&mut self, appearing: bool) {
        let to = if appearing { 1.0 } else { 0.0 };
        if self.system.reduce_motion() {
            self.reading_fade = None;
            self.reading_opacity = to;
            self.plain.stop_timer(Timer::Reading);
            return;
        }
        // 隠れているウィンドウを出すときは，透明から始める
        let from = if self.reading_scene.is_some() {
            self.reading_opacity
        } else {
            0.0
        };
        self.reading_opacity = from;
        self.reading_fade = Some(motion::Fade {
            from,
            to,
            start: Instant::now(),
        });
        self.plain.start_timer(Timer::Reading, FRAME_MILLISECONDS);
    }

    /// 読みのウィンドウの濃さの 1 フレーム．終わったら時計を止め，消し終えたらウィンドウを隠す
    fn step_reading(&mut self) {
        let Some(fade) = self.reading_fade else {
            self.plain.stop_timer(Timer::Reading);
            return;
        };
        let now = Instant::now();
        self.reading_opacity = fade.opacity_at(now);
        if fade.is_done(now) {
            self.reading_fade = None;
            self.reading_opacity = fade.to;
            self.plain.stop_timer(Timer::Reading);
            if self.reading.is_none() {
                self.hide_reading();
                return;
            }
        }
        let (Some(scene), Some(theme)) = (self.reading_scene.clone(), self.theme.clone()) else {
            return;
        };
        let Ok(measure) = self
            .renderer
            .measure(&theme, self.presentation.font_size as f32)
        else {
            return;
        };
        let opacity = self.reading_opacity;
        let window = if self.reading_on_glass {
            &mut self.reading_glass
        } else {
            &mut self.reading_plain
        };
        let _ = window.draw(&self.renderer, &scene, &measure, opacity);
    }

    fn hide_reading(&mut self) {
        self.reading_window().hide();
        self.reading_scene = None;
        self.reading_fade = None;
        self.reading_opacity = 1.0;
        self.plain.stop_timer(Timer::Reading);
    }

    /// 読みのウィンドウを描き直す．候補のウィンドウ・予測のウィンドウ・吹き出しを置いたあとに呼び，組み立て中の文字の行の上の，それらに重ならない所に置く
    /// (上がふさがっていれば下など．どこにも置けなければ出さない)．消している途中は，消す前の場面を薄くしていく．
    /// 読み上げはしない(打つたびに変わるので)
    fn refresh_reading(
        &mut self,
        theme: &ResolvedTheme,
        dark: bool,
        measure: &render::TextMeasure,
    ) {
        if theme.backdrop != self.reading_on_glass {
            self.reading_window().hide();
            self.reading_on_glass = theme.backdrop;
        }
        let style = Look::new(theme, self.presentation.font_size as f32);
        let scene = match &self.reading {
            Some(reading) => Some(scene::surround(
                scene::reading(reading, &style, measure),
                theme,
                Surround::Shadow,
            )),
            // 消している途中
            None if self.reading_fade.is_some() => self.reading_scene.clone(),
            None => None,
        };
        let (Some(scene), Some(anchor)) = (scene, self.reading_anchor.clone()) else {
            self.hide_reading();
            return;
        };
        let occupied: Vec<placement::Edges> = [
            self.window().body(),
            self.prediction_window().body(),
            self.bubble.body(),
        ]
        .into_iter()
        .flatten()
        .collect();
        let opacity = self.reading_opacity;
        let window = if self.reading_on_glass {
            &mut self.reading_glass
        } else {
            &mut self.reading_plain
        };
        window.set_chrome(theme.backdrop, dark, theme.frame);
        if window.place_clear(&anchor, &scene, tokens::size::reading::GAP, &occupied) {
            let _ = window.draw(&self.renderer, &scene, measure, opacity);
            self.reading_scene = Some(scene);
        } else {
            // 置く所が無い．次に置けるようになったら(ウィンドウが動いたら)出す
            self.reading_scene = None;
        }
    }

    fn prediction_window(&self) -> &Window {
        if self.prediction_on_glass {
            &self.prediction_glass
        } else {
            &self.prediction_plain
        }
    }

    /// 予測のウィンドウを描き直す．候補のウィンドウとは別のウィンドウで，組み立て中の文字の右に置く(候補のウィンドウの出し入れとは関わらない)
    fn refresh_prediction(
        &mut self,
        theme: &ResolvedTheme,
        dark: bool,
        measure: &render::TextMeasure,
    ) {
        let style = Look::new(theme, self.presentation.font_size as f32);
        let scene = self.prediction.as_ref().map(|prediction| {
            scene::surround(
                scene::prediction(prediction, &style, measure),
                theme,
                Surround::Shadow,
            )
        });
        if theme.backdrop != self.prediction_on_glass {
            self.prediction_window().hide();
            self.prediction_on_glass = theme.backdrop;
        }
        // 候補のウィンドウを置いている側．その側へは，予測のウィンドウを行と候補のウィンドウのあいだまでしか出さない
        let candidates_above = self.window().is_placed_above();
        match (&scene, self.prediction_anchor.clone()) {
            (Some(scene), Some(anchor)) => {
                let window = if self.prediction_on_glass {
                    &mut self.prediction_glass
                } else {
                    &mut self.prediction_plain
                };
                window.set_chrome(theme.backdrop, dark, theme.frame);
                window.place_beside(
                    &anchor,
                    scene,
                    tokens::size::prediction::GAP,
                    candidates_above,
                    ANCHOR_GAP,
                );
                let _ = window.draw(&self.renderer, scene, measure, 1.0);
                if std::mem::take(&mut self.prediction_changed) && system::screen_reader() {
                    if let Some(prediction) = &self.prediction {
                        let text = format!("{}{}", prediction.typed, prediction.completion);
                        self.prediction_window()
                            .announce(&strings::prediction(&text));
                    }
                }
            }
            _ => self.prediction_window().hide(),
        }
        self.prediction_scene = scene;
    }

    /// ナレーターが動いているときだけ，選んでいる候補・注目している文節・案内を読み上げる
    fn announce(&mut self) {
        let text = match &self.content {
            Content::Candidates(list) => announce::candidates(list),
            Content::BranchMap(map) => announce::branch_map(map),
            Content::Note(note) => Some(note.text.clone()),
            Content::Hidden | Content::Mode(_) => None,
        };
        if text.is_none() || !system::screen_reader() {
            return;
        }
        if let Some(text) = self.announcer.next(text) {
            self.window().announce(&text);
        }
    }

    /// 語の意味の吹き出しを，候補のウィンドウの横に出す・動かす・隠す．window は候補のウィンドウの場面(影を足す前)．
    /// 吹き出しは自分で背景を塗るウィンドウなので，すりガラスの背景を使わない見た目(backdrop なし)で描く
    fn refresh_bubble(&mut self, window: Option<&Scene>, font_size: f32, now: Instant) {
        let shown = match (&self.content, window) {
            (Content::Candidates(list), Some(window)) => scene::bubble::for_list(list, window),
            (Content::BranchMap(map), Some(window)) => scene::bubble::for_branch(map, window),
            _ => None,
        }
        .map(|(note, others, row)| (note.clone(), others, row));
        let (Some((note, others, row)), Some((body, work))) =
            (shown, self.window().body_and_work_area())
        else {
            self.hide_bubble();
            return;
        };
        let look = self.system.look(false);
        let theme = ResolvedTheme::resolve(
            &self.presentation.theme,
            self.presentation.custom_theme.as_ref(),
            &look,
        );
        let Ok(measure) = self.renderer.measure(&theme, font_size) else {
            return;
        };
        let scale = self.window().scale();
        let style = Look {
            pixel_scale: scale,
            ..Look::new(&theme, font_size)
        };
        let dips = |rect: &placement::Edges| {
            scene::Frame::new(
                rect.left as f32 / scale,
                rect.top as f32 / scale,
                (rect.right - rect.left) as f32 / scale,
                (rect.bottom - rect.top) as f32 / scale,
            )
        };
        let anchor = dips(&body);
        let screen = dips(&work);
        // 候補のウィンドウの場面の座標(本体が原点)を，画面の論理ピクセルに直す
        let on_screen = |frame: &scene::Frame| frame.offset(anchor.x, anchor.y);
        let mut keep_clear: Vec<scene::Frame> = window
            .map(|window| window.keep_clear.iter().map(on_screen).collect())
            .unwrap_or_default();
        // ウィンドウの中の行の文字のすぐ右に置くとき(一覧だけ)は，行の背景ではなく文字とタグの範囲を避ける
        let mut inside = window
            .and_then(|window| window.inside.as_ref())
            .map(|inside| inside.offset(anchor.x, anchor.y));
        // 入力中の文字の行も覆わない
        if let Some(caret) = &self.anchor {
            let line = scene::Frame::new(
                screen.x,
                caret.y as f32 / scale,
                screen.width,
                (caret.height.max(1) as f32) / scale,
            );
            keep_clear.push(line);
            if let Some(inside) = &mut inside {
                inside.obstacles.push(line);
            }
        }
        let bubble = scene::bubble::bubble(&note, others, &style, &measure);
        let placement = scene::bubble::place(
            on_screen(&row),
            anchor,
            (bubble.width, bubble.height),
            screen,
            &keep_clear,
            inside.as_ref(),
            &scene::bubble::Metrics::tokens(theme.is_rounded()),
        );
        let drawn = scene::bubble::bubble_scene(&bubble, &placement, &style, &measure);
        // 選んでいる候補が変わったら付いて動く(視覚効果を減らす設定ならすぐ移す)．
        // 候補のウィンドウを置き直したときは，前の場所から滑らせずにウィンドウに付けてすぐ移す
        let target = (placement.window.x, placement.window.y);
        let anchor_now = (body.left, body.top, scale);
        let window_moved = self.bubble_anchor.is_some_and(|shown| shown != anchor_now);
        self.bubble_anchor = Some(anchor_now);
        if window_moved {
            self.bubble_glide = None;
        }
        let moving = self.bubble_glide.map(|glide| glide.to);
        if moving != Some(target)
            && motion::glides_bubble(
                self.bubble_at,
                target,
                window_moved,
                self.system.reduce_motion(),
            )
        {
            let from = self
                .bubble_glide
                .map_or(self.bubble_at.unwrap_or(target), |glide| glide.size_at(now));
            self.bubble_glide = Some(motion::Resize {
                from,
                to: target,
                start: now,
            });
            self.window().start_timer(Timer::Motion, FRAME_MILLISECONDS);
        }
        let (x, y) = match self.bubble_glide {
            Some(glide) if !glide.is_done(now) => glide.size_at(now),
            _ => {
                self.bubble_glide = None;
                target
            }
        };
        self.bubble_at = Some(target);
        self.bubble.set_chrome(false, look.dark, theme.frame);
        // 位置と大きさは候補のウィンドウの拡大率で決める(吹き出しのウィンドウは隠れているあいだ前の画面の拡大率のままのことがある)
        self.bubble.place_at(
            (x * scale).round() as i32,
            (y * scale).round() as i32,
            &drawn,
            scale,
        );
        let opacity = self.opacity;
        // 吹き出しのウィンドウは置いたあとの画面の拡大率で描く
        let bubble_scale = self.bubble.scale();
        if self.bubble_drawn.as_ref() != Some(&(drawn.clone(), opacity, bubble_scale)) {
            let painted = self.bubble.draw(&self.renderer, &drawn, &measure, opacity);
            self.bubble_drawn = painted
                .is_ok()
                .then(|| (drawn.clone(), opacity, bubble_scale));
        }
        self.bubble_scene = Some(drawn);
    }

    fn hide_bubble(&mut self) {
        self.bubble.hide();
        self.bubble_scene = None;
        self.bubble_drawn = None;
        self.bubble_at = None;
        self.bubble_anchor = None;
        self.bubble_glide = None;
    }

    fn refresh(&mut self) {
        let look = self.system.look(self.backdrop);
        let theme = ResolvedTheme::resolve(
            &self.presentation.theme,
            self.presentation.custom_theme.as_ref(),
            &look,
        );
        let font_size = self.presentation.font_size as f32;
        let Ok(measure) = self.renderer.measure(&theme, font_size) else {
            return;
        };
        self.refresh_prediction(&theme, look.dark, &measure);
        let mut style = Look::new(&theme, font_size);
        style.rest_opacity = self.rest_opacity;
        (style.held, style.hint_opacity) = self.hint_hold.shown(Instant::now());
        if let Some(anchor) = &self.anchor {
            self.window().approach(anchor);
        }
        style.pixel_scale = self.window().scale();
        // 分岐図で同じ文節を選んでいるあいだは，ウィンドウの幅を広げるだけで狭めない
        style.min_width = self.steady.min_width();
        self.shrink_floor(&mut style, &measure, Instant::now());
        let build = |content: &Content, style: &Look| match content {
            Content::Hidden => None,
            Content::Candidates(list) => Some(scene::candidate_list(list, style, &measure)),
            Content::BranchMap(map) => Some(scene::branch_map(map, style, &measure)),
            Content::Note(note) => Some(scene::note(note, style, &measure)),
            Content::Mode(label) => Some(scene::mode(label, style, &measure)),
        };
        let mut scene = build(&self.content, &style);
        // 候補のウィンドウは，大きさが変わるときに枠線を滑らかに動かす(背景と枠線は途中の大きさで描き，中身は新しい配置のまま)
        let now = Instant::now();
        let is_list = matches!(self.content, Content::Candidates(_) | Content::BranchMap(_));
        // 打っているあいだの候補(どれも選んでいない一覧)は打つたびに中身が変わるので，枠線を動かさずにすぐ変える(macOS と同じ)
        let typing =
            matches!(&self.content, Content::Candidates(list) if list.selected_entry.is_none());
        // 分岐図は，ウィンドウの大きさと中身をその瞬間に替える(動いているあいだは候補を読めないため．macOS #566 と同じ)
        let instant = typing || matches!(self.content, Content::BranchMap(_));
        let natural = scene.as_ref().map(|scene| (scene.width, scene.height));
        if instant {
            self.resize = None;
        }
        if let (true, false, Some(natural)) = (is_list, instant, natural) {
            if let Some(size) = self.moving_size(natural, now) {
                scene = build(
                    &self.content,
                    &Look {
                        size: Some(size),
                        ..style
                    },
                );
            }
            self.shown_size = scene.as_ref().map(|scene| (scene.width, scene.height));
        } else if instant {
            self.shown_size = natural;
        } else {
            self.shown_size = None;
            self.resize = None;
        }
        // 吹き出しの三角で指す行は，影を足す前の場面(本体が原点)の座標で探す
        let bare = scene.clone();
        let scene = scene.map(|scene| scene::surround(scene, &theme, Surround::Shadow));
        // あとから届いた中身は，前の中身の上に重ねて濃くしていく(一覧だけ．分岐図はその瞬間に差し替える)
        let branch = matches!(self.content, Content::BranchMap(_));
        if std::mem::take(&mut self.arrived) && is_list && !branch {
            self.crossfade = self.scene.clone().map(|shown| (shown, now));
        } else if branch {
            self.crossfade = None;
        }
        if self
            .crossfade
            .as_ref()
            .is_some_and(|(_, start)| now.duration_since(*start) >= motion::crossfade_duration())
        {
            self.crossfade = None;
        }
        if self.resize.is_some() || self.crossfade.is_some() || self.bubble_glide.is_some() {
            self.window().start_timer(Timer::Motion, FRAME_MILLISECONDS);
        }
        let on_glass = theme.backdrop;
        if on_glass != self.on_glass {
            // ウィンドウを替える．動いている時計も移す
            self.window().hide();
            self.drawn = None;
            self.window().stop_timer(Timer::Fade);
            self.window().stop_timer(Timer::Mode);
            self.window().stop_timer(Timer::Hold);
            self.hold_polling = false;
            self.on_glass = on_glass;
            if !matches!(self.fade, Fade::None) {
                self.window().start_timer(Timer::Fade, FRAME_MILLISECONDS);
            }
            if matches!(self.content, Content::Mode(_)) && matches!(self.fade, Fade::None) {
                self.window()
                    .start_timer(Timer::Mode, self.presentation.mode_indicator_milliseconds);
            }
        }
        match (&scene, self.anchor.clone()) {
            (Some(scene), Some(anchor)) => {
                self.window()
                    .set_chrome(theme.backdrop, look.dark, theme.frame);
                // 候補を選んでいるあいだ(一覧で選んでいるときと分岐図)は，候補が並び始める辺を動かさない．
                // 打っているあいだの一覧は入力位置に寄せて置き直す(macOS と同じ)
                let placed = self
                    .window()
                    .place(&anchor, scene, ANCHOR_GAP, is_list && !typing);

                let opacity = self.opacity;
                let below = self
                    .crossfade
                    .as_ref()
                    .map(|(shown, start)| (shown, motion::crossfade_opacity(*start, now)));
                let window = if self.on_glass {
                    &mut self.glass
                } else {
                    &mut self.plain
                };
                let scale = window.scale();
                let same = below.is_none()
                    && self.drawn.as_ref() == Some(&(scene.clone(), opacity, scale));
                if !same {
                    let painted = window.draw_over(&self.renderer, below, scene, &measure, opacity);
                    // 重ね変わりの途中に描いたものは次のフレームで描き直すので覚えない
                    self.drawn = (painted.is_ok() && below.is_none())
                        .then(|| (scene.clone(), opacity, scale));
                }
                self.refresh_bubble(bare.as_ref(), font_size, now);
                // 候補のウィンドウを置き直すと一番手前に来る．予測のウィンドウと吹き出しを起こしのときと同じ順に付け直し，
                // 吹き出しを候補のウィンドウの上に戻す(同じ位置の吹き出しは置き直さないので，そのままだと候補のウィンドウの後ろに隠れる)
                if placed {
                    self.prediction_window().raise();
                    self.bubble.raise();
                }
                self.refresh_reading(&theme, look.dark, &measure);
            }
            _ => {
                self.hide_bubble();
                self.window().hide();
                self.drawn = None;
                self.window().stop_timer(Timer::Motion);
                self.shown_size = None;
                self.resize = None;
                self.crossfade = None;
                self.rest_opacity = 1.0;
                self.announcer.reset();
                // 次に出すときに OS の外観を読み直す(設定の変化の知らせが届かなかったときにも，出し直せば今の外観にする)
                self.system.forget();
                self.refresh_reading(&theme, look.dark, &measure);
            }
        }
        self.announce();
        self.scene = scene;
        self.theme = Some(theme);
        self.report_layout();
        self.sync_hold();
    }

    /// 案内を押し続けて出す分岐図を出しているあいだだけ，修飾キーを読む時計を動かす(出していないときは何も読まない)
    fn sync_hold(&mut self) {
        let needs = self.scene.is_some()
            && self.anchor.is_some()
            && matches!(&self.content, Content::BranchMap(map) if map.hints_on_hold == Some(true));
        if needs && !self.hold_polling {
            self.window().start_timer(Timer::Hold, FRAME_MILLISECONDS);
        } else if !needs && self.hold_polling {
            self.window().stop_timer(Timer::Hold);
            self.hint_hold.reset();
        }
        self.hold_polling = needs;
    }

    /// 修飾キーを読み，出す案内が変わるか，濃くしている途中なら描き直す
    fn step_hold(&mut self) {
        if !self.hold_polling {
            self.window().stop_timer(Timer::Hold);
            return;
        }
        let now = Instant::now();
        let changed = self.hint_hold.update(window::held_modifiers(), now);
        // 濃くしている途中は毎フレーム描き，濃くし終えたフレームも 1 回描く(最後のフレームを途中の濃さのまま残さない)
        let fading = self.hint_hold.is_fading(now);
        if changed || fading || std::mem::replace(&mut self.hint_fading, fading) {
            self.refresh();
        }
    }
}
