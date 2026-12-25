#![forbid(unsafe_code)]

//! パレットのウィンドウ(Windows の palette/ffi/window.rs と同じ役)．候補のウィンドウと同じく，枠の無い・フォーカスを奪わない GTK のウィンドウに描く

use crate::app::render::{Renderer, Result, TextMeasure};
use crate::geometry::Bounds;
use crate::scene::Scene;
use linux_ui::cairo::ImageSurface;
use linux_ui::gtk::{self, PointerEvent, Popup, ScreenRect, Timeout};
use std::cell::{Cell, RefCell};

/// ウィンドウに届いたことのうち，パレットが扱うもの．座標はウィンドウの中の論理ピクセル
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Event {
    Press(f32, f32),
    Move(f32, f32),
    /// ポインタがウィンドウの外に出た
    Leave,
    /// ホイールを回した目盛りの数(奥へ回すと正．細かく回せるホイールは端数になる)
    Wheel(f32),
    /// 描き直しを求められた．Linux では届かない(ウィンドウは最後に描いた画像を持ち，GTK が求めたらその画像を出す)
    #[allow(dead_code)]
    Paint,
    /// 動きの次のフレームを描く時刻になった(start_motion_timer)
    Tick,
}

pub type Handler = fn(Event);

thread_local! {
    /// 全体の倍率(設定のパレットの倍率)．画面の倍率に掛けて，ウィンドウの大きさ・描く細かさ・押した位置をまとめて変える．
    /// ウィンドウはプロセスに 1 つで，GTK から呼ばれる関数(押した位置を論理ピクセルにするところ)からも読むので，ウィンドウの外に置く
    static ZOOM: Cell<f32> = const { Cell::new(1.0) };
}

pub struct Window {
    popup: Popup,
    handler: Handler,
    timer: RefCell<Option<Timeout>>,
}

/// 画面の倍率(整数)と文字の倍率(デスクトップの拡大の設定)の大きい方に，パレットの倍率を掛けたもの
fn scale_of(factor: i32) -> f32 {
    (factor as f32).max(gtk::appearance().text_scale) * ZOOM.with(Cell::get)
}

impl Window {
    pub fn create(handler: Handler) -> Result<Self> {
        let popup = Popup::new().ok_or(crate::app::render::Error)?;
        let factor = popup.scale_factor();
        popup.on_press(move |x, y| {
            let scale = scale_of(factor);
            handler(Event::Press(x as f32 / scale, y as f32 / scale));
        });
        popup.on_pointer(move |event| {
            let scale = scale_of(factor);
            handler(match event {
                PointerEvent::Move(x, y) => Event::Move(x as f32 / scale, y as f32 / scale),
                PointerEvent::Leave => Event::Leave,
                PointerEvent::Wheel(notches) => Event::Wheel(notches),
            });
        });
        Ok(Self {
            popup,
            handler,
            timer: RefCell::new(None),
        })
    }

    pub fn scale(&self) -> f32 {
        scale_of(self.popup.scale_factor())
    }

    pub fn set_zoom(&self, zoom: f32) {
        ZOOM.with(|cell| cell.set(zoom));
    }

    /// caret のある画面の，パネルを除いた広さ．分からなければ十分に広い範囲
    pub fn work_area(caret: Bounds) -> Bounds {
        match gtk::work_area_at(caret.left, caret.top) {
            Some(area) => Bounds {
                left: area.x,
                top: area.y,
                right: area.x + area.width,
                bottom: area.y + area.height,
            },
            None => Bounds {
                left: i32::MIN / 2,
                top: i32::MIN / 2,
                right: i32::MAX / 2,
                bottom: i32::MAX / 2,
            },
        }
    }

    /// マウスの位置(入力位置が分からないときに，その近くに出す)
    pub fn cursor() -> Bounds {
        let (x, y) = gtk::pointer_position().unwrap_or((0, 0));
        Bounds {
            left: x,
            top: y,
            right: x + 1,
            bottom: y + 1,
        }
    }

    /// ポインタの今の位置(ウィンドウの中の論理ピクセル)
    pub fn pointer(&self) -> (f32, f32) {
        let scale = self.scale();
        // 分からなければ，ウィンドウの外の位置にする(動いていない最初の知らせと取り違えない)
        let (x, y) = self.popup.pointer_position().unwrap_or((-1, -1));
        (x as f32 / scale, y as f32 / scale)
    }

    /// Windows では置く先の画面の拡大率に合わせるために先に動かす．Linux の倍率は画面によらないので，何もしない
    pub fn move_to(&self, _x: i32, _y: i32) {}

    pub fn show_at(&self, x: i32, y: i32, width: i32, height: i32) {
        self.popup.show_at(ScreenRect {
            x,
            y,
            width: width.max(1),
            height: height.max(1),
        });
    }

    pub fn hide(&self) {
        self.stop_motion_timer();
        self.popup.hide();
    }

    pub fn start_motion_timer(&self, milliseconds: u32) {
        let handler = self.handler;
        let timeout = Timeout::start(milliseconds, move || handler(Event::Tick));
        self.replace_timer(Some(timeout));
    }

    pub fn stop_motion_timer(&self) {
        self.replace_timer(None);
    }

    /// 時計を入れ替える．時計の中(その時計の関数の実行中)から呼ばれることがあるので，前の時計は借りを返してから止める
    fn replace_timer(&self, timeout: Option<Timeout>) {
        let previous = match self.timer.try_borrow_mut() {
            Ok(mut timer) => std::mem::replace(&mut *timer, timeout),
            Err(_) => None,
        };
        drop(previous);
    }

    pub fn draw(
        &mut self,
        renderer: &Renderer,
        scene: &Scene,
        measure: &TextMeasure,
    ) -> Result<()> {
        let scale = self.scale();
        let picture = ImageSurface::new(
            ((scene.width * scale).ceil() as u32).max(1),
            ((scene.height * scale).ceil() as u32).max(1),
        )?;
        renderer.paint(&picture.context()?, scene, measure, scale, 1.0)?;
        self.popup.present(picture);
        Ok(())
    }

    /// スクリーンリーダーに text を読み上げてもらう．前の読み上げを打ち切り，今の選択を読む
    pub fn announce(&self, text: &str) {
        self.popup.announce(text);
    }
}
