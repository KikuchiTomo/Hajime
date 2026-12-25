#![forbid(unsafe_code)]

//! 候補のウィンドウ(Windows の app/window.rs と同じ役)．GTK 3 の，枠の無い・フォーカスを奪わない・背景の透けるウィンドウに cairo で描く．
//! 位置と大きさは画面のピクセルで扱う(Fcitx 5 が知らせる入力位置と同じ単位)

use super::placement::{beside, clear_of, position, Edges, Placed, Side};
use super::render::{Renderer, Result, TextMeasure};
use crate::scene::Scene;
use crate::theme::Color;
use ipc::Rect;
use linux_ui::cairo::ImageSurface;
use linux_ui::gtk::{self, Popup, ScreenRect, Timeout};
use std::cell::{Cell, RefCell};
use std::os::unix::net::{UnixListener, UnixStream};
use std::sync::OnceLock;

/// 時計の種類
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Timer {
    /// モード表示を出しておく時間
    Mode = 0,
    /// フェード(出し始めの濃さ・モード表示を消す)の 1 フレーム
    Fade = 1,
    /// ウィンドウの大きさの動きと，あとから届いた中身の重ね変わりの 1 フレーム
    Motion = 2,
    /// 押し続けて出すキーの案内のために，修飾キーの状態を読む 1 フレーム(案内を押し続けて出す分岐図を出しているあいだだけ)
    Hold = 3,
    /// 入力中の読みのウィンドウを出す・消すときの濃さの 1 フレーム
    Reading = 4,
    /// 分岐図で小さくなった枝を保つ時間が過ぎるのを待つ(縮め始める時刻に 1 回)
    Shrink = 5,
}

const TIMERS: usize = 6;

/// 押している修飾キー(Shift・Ctrl・Alt)を読む．押し続けて出すキーの案内に使う．
/// 読むのはこの 3 つだけ(案内の出し分けに要るのは修飾キーだけで，文字のキーを読むと入力の内容が分かってしまうため)．
/// 読んだ状態はログにも通信にも出さない
pub fn held_modifiers() -> crate::scene::Held {
    let (shift, control, alt) = gtk::held_modifiers();
    crate::scene::Held {
        shift,
        control,
        alt,
    }
}

struct Callbacks {
    inbox: fn(),
    timer: fn(Timer),
    /// ウィンドウの中を押した(ウィンドウの中のピクセルの座標)
    click: fn(i32, i32),
    /// デスクトップの外観やアニメーションの設定が変わった
    settings: fn(),
}

static CALLBACKS: OnceLock<Callbacks> = OnceLock::new();

/// paint は使わない(ウィンドウは最後に描いた画像を持ち，GTK が描き直しを求めたらその画像を出す)
pub fn set_callbacks(
    inbox: fn(),
    timer: fn(Timer),
    _paint: fn(),
    click: fn(i32, i32),
    settings: fn(),
) {
    let _ = CALLBACKS.set(Callbacks {
        inbox,
        timer,
        click,
        settings,
    });
    gtk::on_appearance_changed(|| {
        super::system::settings_changed();
        if let Some(callbacks) = CALLBACKS.get() {
            (callbacks.settings)();
        }
    });
}

/// ウィンドウの種類の名前
pub type Class = &'static str;

pub mod class {
    pub const CANDIDATE: &str = "hajime.candidate";
    pub const CANDIDATE_GLASS: &str = "hajime.candidate.glass";
    pub const PREDICTION: &str = "hajime.prediction";
    pub const PREDICTION_GLASS: &str = "hajime.prediction.glass";
    pub const MEANING: &str = "hajime.meaning";
    pub const READING: &str = "hajime.reading";
    pub const READING_GLASS: &str = "hajime.reading.glass";
}

pub struct Window {
    popup: Popup,
    /// 出しているウィンドウを入力位置の上と下のどちらに置いたか．出しているあいだは同じ側に置き続ける
    /// (打つたびにウィンドウが上下に跳ねないように．macOS の PanelPlacement と同じ)
    side: Cell<Option<Side>>,
    /// 候補を選んでいるときに置いたウィンドウ．続けて選んでいるあいだは，候補が並び始める辺をこのウィンドウから動かさない
    held: Cell<Option<Placed>>,
    /// 最後に置いた本体の枠(画面のピクセル)．隠したら None．語の意味の吹き出しを候補のウィンドウの横に置くのと，読みのウィンドウをほかのウィンドウに重ねずに置くのに使う
    body: Cell<Option<Edges>>,
    /// 最後に出したウィンドウの位置と大きさ(画面のピクセル)．隠したら None．同じ位置と大きさで出しているあいだは置き直さない
    shown: Cell<Option<ScreenRect>>,
    timers: RefCell<[Option<Timeout>; TIMERS]>,
}

/// 候補の指示が届いたことを，読むスレッドからウィンドウのスレッドに知らせる仕組み
pub struct Notifier {
    notifier: gtk::Notifier,
}

impl Notifier {
    pub fn notify(&self) {
        self.notifier.notify();
    }
}

fn on_inbox() {
    if let Some(callbacks) = CALLBACKS.get() {
        (callbacks.inbox)();
    }
}

/// GTK は画面の倍率を自分で読むので，することは無い
pub fn make_dpi_aware() {}

/// 同じログインのセッションで候補ウィンドウを 1 つだけ動かす印(エンジンのソケットと同じフォルダに作る，待ち受けるだけのソケット)．
/// エンジンは新しくつないできた候補ウィンドウに切り替えて前の接続を閉じるので，2 つ動くと互いの接続を閉じ合い，出している候補が消える．
/// すでにほかの候補ウィンドウが動いていれば None(このプロセスは終わる)．返した印はプロセスが終わるまで持つ
pub fn single_instance() -> Option<UnixListener> {
    let path = ipc::unix::socket_path("candidate-ui").ok()?;
    let listener = match UnixListener::bind(&path) {
        Ok(listener) => listener,
        Err(_) => {
            // 前の候補ウィンドウが残したソケット(つないでも誰も受けない)なら，消して作り直す
            if UnixStream::connect(&path).is_ok() {
                return None;
            }
            std::fs::remove_file(&path).ok()?;
            UnixListener::bind(&path).ok()?
        }
    };
    // Fcitx 5 のアドオンは，候補ウィンドウが動いているかをこのソケットにつないで確かめる．
    // つないできた接続はすぐ閉じる(受けずに置くと，待ちの列が埋まってつなげなくなる)
    let acceptor = listener.try_clone().ok()?;
    std::thread::Builder::new()
        .name("hajime-candidate-ui-alive".into())
        .spawn(move || {
            for stream in acceptor.incoming() {
                drop(stream);
            }
        })
        .ok()?;
    Some(listener)
}

/// GTK を使えるようにする．画面(X11)につなげなければ false．ウィンドウを作る前に呼ぶ
pub fn start() -> bool {
    gtk::init()
}

pub fn run_message_loop() {
    gtk::run();
}

/// anchor のある画面の，パネルを除いた広さ．分からなければ十分に広い範囲
fn work_area(anchor: &Edges) -> Edges {
    gtk::work_area_at(anchor.left, anchor.top).map_or(Edges::UNBOUNDED, |area| Edges {
        left: area.x,
        top: area.y,
        right: area.x + area.width,
        bottom: area.y + area.height,
    })
}

impl Window {
    /// class はウィンドウの種類の名前(Linux では使わない)．shadow は OS がウィンドウの影を付けるか(Linux では付けない．影は中身の側が描く)
    pub fn create(_class: Class, _shadow: bool) -> Result<Self> {
        let popup = Popup::new().ok_or(super::render::Error)?;
        popup.on_press(|x, y| {
            if let Some(callbacks) = CALLBACKS.get() {
                (callbacks.click)(x, y);
            }
        });
        Ok(Self {
            popup,
            side: Cell::new(None),
            held: Cell::new(None),
            body: Cell::new(None),
            shown: Cell::new(None),
            timers: RefCell::default(),
        })
    }

    pub fn notifier(&self) -> Notifier {
        Notifier {
            notifier: gtk::Notifier::new(on_inbox),
        }
    }

    /// 1 ドット(論理ピクセル)のデバイスのピクセル数．画面の倍率(整数)と文字の倍率(デスクトップの拡大の設定)の大きい方
    pub fn scale(&self) -> f32 {
        (self.popup.scale_factor() as f32).max(gtk::appearance().text_scale)
    }

    /// Windows では置く先の画面の拡大率に合わせるために先に動かす．Linux の倍率は画面によらないので，何もしない
    pub fn approach(&self, _anchor: &Rect) {}

    /// 背景をすりガラスにはできない(どのデスクトップでも使える API が無い)．glass は色で塗る
    pub fn supports_backdrop(&self) -> bool {
        false
    }

    /// ウィンドウの背景と角と枠線は，どれも中身の側(scene)が描く
    pub fn set_chrome(&self, _backdrop: bool, _dark: bool, _border: Color) {}

    pub fn start_timer(&self, timer: Timer, milliseconds: u32) {
        let timeout = Timeout::start(milliseconds, move || {
            if let Some(callbacks) = CALLBACKS.get() {
                (callbacks.timer)(timer);
            }
        });
        self.set_timer(timer, Some(timeout));
    }

    pub fn stop_timer(&self, timer: Timer) {
        self.set_timer(timer, None);
    }

    /// 時計を入れ替える．時計の中(その時計の関数の実行中)から呼ばれることがあるので，前の時計は借りを返してから止める
    fn set_timer(&self, timer: Timer, timeout: Option<Timeout>) {
        let previous = match self.timers.try_borrow_mut() {
            Ok(mut timers) => std::mem::replace(&mut timers[timer as usize], timeout),
            Err(_) => None,
        };
        drop(previous);
    }

    /// このウィンドウを押しても受けず，下のウィンドウ(入力先のアプリ)に通す．予測のウィンドウと読みのウィンドウに使う(押した位置を候補のウィンドウのものと取り違えないため)
    pub fn pass_clicks_through(&self) {
        self.popup.pass_clicks_through();
    }

    /// ウィンドウを入力位置の上に置いているか(出していない・下に置いているなら false)．予測のウィンドウを候補のウィンドウに重ねずに置くのに使う
    pub fn is_placed_above(&self) -> bool {
        self.side.get() == Some(Side::Above)
    }

    /// 本体(scene.body)を anchor(組み立て中の文字)の右端のすぐ右に，縦の中央をそろえて置く．予測のウィンドウに使う
    /// (決まりは Windows の app/window.rs と同じ)
    pub fn place_beside(
        &self,
        anchor: &Rect,
        scene: &Scene,
        gap: f32,
        candidates_above: bool,
        candidate_gap: i32,
    ) {
        let scale = self.scale();
        let anchor_rect = Edges::of_anchor(anchor);
        let work = work_area(&anchor_rect);
        let pixels = |value: f32| (value * scale).round() as i32;
        let (x, y) = beside(
            &anchor_rect,
            &work,
            pixels(scene.body.width),
            pixels(scene.body.height),
            pixels(gap),
            if candidates_above {
                Side::Above
            } else {
                Side::Below
            },
            candidate_gap,
        );
        self.body.set(Some(Edges {
            left: x,
            top: y,
            right: x + pixels(scene.body.width),
            bottom: y + pixels(scene.body.height),
        }));
        self.show_at(
            x - pixels(scene.body.x),
            y - pixels(scene.body.y),
            (scene.width * scale).ceil() as i32,
            (scene.height * scale).ceil() as i32,
        );
    }

    /// 本体(scene.body)を line(組み立て中の文字の行)のすぐ上に，左をそろえて置く．入力中の読みのウィンドウに使う．
    /// gap は行やほかのウィンドウとのあいだ(論理ピクセル)．occupied は出しているほかのウィンドウの本体(画面のピクセル)で，それらと行には重ねない．
    /// 上がふさがっていれば下など，空いている所に置く(clear_of)．どこにも置けなければウィンドウを隠して false を返す
    pub fn place_clear(&self, line: &Rect, scene: &Scene, gap: f32, occupied: &[Edges]) -> bool {
        let scale = self.scale();
        let line_rect = Edges::of_anchor(line);
        let work = work_area(&line_rect);
        let pixels = |value: f32| (value * scale).round() as i32;
        let Some((x, y)) = clear_of(
            &line_rect,
            &work,
            pixels(scene.body.width),
            pixels(scene.body.height),
            pixels(gap),
            occupied,
        ) else {
            self.hide();
            return false;
        };
        self.body.set(Some(Edges {
            left: x,
            top: y,
            right: x + pixels(scene.body.width),
            bottom: y + pixels(scene.body.height),
        }));
        self.show_at(
            x - pixels(scene.body.x),
            y - pixels(scene.body.y),
            (scene.width * scale).ceil() as i32,
            (scene.height * scale).ceil() as i32,
        );
        true
    }

    /// 最後に置いた本体の枠(画面のピクセル)．出していなければ None．読みのウィンドウをほかのウィンドウに重ねずに置くのに使う
    pub fn body(&self) -> Option<Edges> {
        self.body.get()
    }

    /// 本体(scene.body)を入力位置の下(入らなければ上)に置く．影や余白はそのまわりにはみ出す．
    /// holds なら，前も選んでいたときに置いたウィンドウから候補が並び始める辺(上と左)を動かさない(position)．
    /// ウィンドウを置き直した(一番手前に出し直した)なら true
    pub fn place(&self, anchor: &Rect, scene: &Scene, gap: i32, holds: bool) -> bool {
        let scale = self.scale();
        let anchor_rect = Edges::of_anchor(anchor);
        let work = work_area(&anchor_rect);
        let pixels = |value: f32| (value * scale).round() as i32;
        let held = if holds { self.held.get() } else { None };
        let (x, y, side) = position(
            &anchor_rect,
            &work,
            pixels(scene.body.width),
            pixels(scene.body.height),
            gap,
            self.side.get(),
            held.as_ref(),
        );
        self.side.set(Some(side));
        self.held.set(holds.then_some(Placed {
            x,
            y,
            side,
            anchor: anchor_rect,
        }));
        self.body.set(Some(Edges {
            left: x,
            top: y,
            right: x + pixels(scene.body.width),
            bottom: y + pixels(scene.body.height),
        }));
        self.show_at(
            x - pixels(scene.body.x),
            y - pixels(scene.body.y),
            (scene.width * scale).ceil() as i32,
            (scene.height * scale).ceil() as i32,
        )
    }

    /// スクリーンリーダーに text を読み上げてもらう．前の読み上げを打ち切り，今の選択を読む
    pub fn announce(&self, text: &str) {
        self.popup.announce(text);
    }

    /// 最後に置いた本体の枠と，それがある画面の使える範囲(どちらも画面のピクセル)．出していなければ None
    pub fn body_and_work_area(&self) -> Option<(Edges, Edges)> {
        let body = self.body.get()?;
        Some((body, work_area(&body)))
    }

    /// 本体(scene.body)の左上を画面の (x, y)(ピクセル)に置いて出す．語の意味の吹き出しに使う．
    /// scale は (x, y) を決めた拡大率(候補のウィンドウの拡大率)
    pub fn place_at(&self, x: i32, y: i32, scene: &Scene, scale: f32) {
        let pixels = |value: f32| (value * scale).round() as i32;
        self.body.set(Some(Edges {
            left: x,
            top: y,
            right: x + pixels(scene.body.width),
            bottom: y + pixels(scene.body.height),
        }));
        self.show_at(
            x - pixels(scene.body.x),
            y - pixels(scene.body.y),
            (scene.width * scale).ceil() as i32,
            (scene.height * scale).ceil() as i32,
        );
    }

    /// 出しているウィンドウを最前面に付け直す．位置・大きさ・中身は変えず，描き直さない(隠しているウィンドウは出さない)
    pub fn raise(&self) {
        if self.shown.get().is_some() {
            self.popup.raise();
        }
    }

    /// ウィンドウを (x, y) に width × height で出す(画面のピクセル)．前と同じ位置と大きさで出していれば何もしない．置き直したなら true
    fn show_at(&self, x: i32, y: i32, width: i32, height: i32) -> bool {
        let rect = ScreenRect {
            x,
            y,
            width,
            height,
        };
        if self.shown.get() == Some(rect) {
            return false;
        }
        self.shown.set(Some(rect));
        self.popup.show_at(rect);
        true
    }

    pub fn hide(&self) {
        self.side.set(None);
        self.held.set(None);
        self.body.set(None);
        self.shown.set(None);
        self.popup.hide();
    }

    /// scene をこのウィンドウに描く．opacity は全体の濃さ
    pub fn draw(
        &mut self,
        renderer: &Renderer,
        scene: &Scene,
        measure: &TextMeasure,
        opacity: f32,
    ) -> Result<()> {
        self.draw_over(renderer, None, scene, measure, opacity)
    }

    /// 前の中身 below を描き，その上に scene を重ねて描く(あとから届いた候補の重ね変わり)．
    /// below の濃さは opacity，scene の濃さは below があれば (opacity × その濃さ)
    pub fn draw_over(
        &mut self,
        renderer: &Renderer,
        below: Option<(&Scene, f32)>,
        scene: &Scene,
        measure: &TextMeasure,
        opacity: f32,
    ) -> Result<()> {
        let scale = self.scale();
        let picture = ImageSurface::new(
            ((scene.width * scale).ceil() as u32).max(1),
            ((scene.height * scale).ceil() as u32).max(1),
        )?;
        let context = picture.context()?;
        match below {
            Some((under, strength)) => {
                renderer.paint(&context, under, measure, scale, opacity)?;
                renderer.paint_over(&context, scene, measure, scale, opacity * strength)?;
            }
            None => renderer.paint(&context, scene, measure, scale, opacity)?,
        }
        drop(context);
        self.popup.present(picture);
        Ok(())
    }
}
