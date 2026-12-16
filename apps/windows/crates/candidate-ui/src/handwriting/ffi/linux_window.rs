#![forbid(unsafe_code)]

//! 手書きのウィンドウ(Windows の handwriting/ffi/window.rs と同じ役)．候補のウィンドウと同じく，枠の無い・フォーカスを奪わない GTK のウィンドウに描く．
//! ウィンドウマネージャーが扱わないウィンドウなので，見出しの帯をつかんで動かす・枠をつかんで大きさを変えるのは，ここでポインタの動きから行う
//! (Windows は WM_NCHITTEST の答えで OS に任せている)

use crate::geometry::Bounds;
use crate::handwriting::layout::{minimum_size, Edge, Hit};
use linux_ui::gtk::{self, Cursor, PointerEvent, Popup, ScreenRect};
use linux_ui::runtime;
use std::cell::Cell;
use std::rc::Rc;

/// ウィンドウに届いたことのうち，手書きのウィンドウが扱うもの．座標はウィンドウの中の論理ピクセル
pub enum Event {
    Press(f32, f32),
    Move(f32, f32),
    Release(f32, f32),
    /// ポインタがウィンドウの外に出た
    Leave,
    /// 押していた状態が切れた．Linux では届かない(X は，押したボタンを離すまで，離した知らせをこのウィンドウに届ける)
    #[allow(dead_code)]
    CaptureLost,
    /// ホイールを回した(奥へ回すと正．候補の行を横に送る)
    Wheel {
        delta: f32,
    },
    /// ウィンドウの大きさが変わった
    Resized,
    RecognizeNow,
    Recognized,
    /// 描き直しを求められた．Linux では届かない(ウィンドウは最後に描いた画像を持ち，GTK が求めたらその画像を出す)
    #[allow(dead_code)]
    Paint,
}

/// ウィンドウから呼ぶ関数．ウィンドウのどこを押したかを尋ねる関数と，起きたことを知らせる関数
pub struct Handlers {
    pub hit: fn(f32, f32) -> Hit,
    pub event: fn(&Event),
}

static HANDLERS: std::sync::OnceLock<Handlers> = std::sync::OnceLock::new();

fn send(event: &Event) {
    if let Some(handlers) = HANDLERS.get() {
        (handlers.event)(event);
    }
}

fn hit(x: f32, y: f32) -> Hit {
    HANDLERS
        .get()
        .map_or(Hit::Nothing, |handlers| (handlers.hit)(x, y))
}

fn recognized() {
    send(&Event::Recognized);
}

/// 認識のスレッドからウィンドウに知らせる仕組み
#[derive(Clone, Copy)]
pub struct Notifier {
    notifier: gtk::Notifier,
}

impl Notifier {
    pub fn recognized(&self) {
        self.notifier.notify();
    }
}

/// つかんで動かしている最中のもの．pointer はつかんだときのポインタの位置，rect はそのときのウィンドウ(どちらも画面のピクセル)
#[derive(Clone, Copy)]
enum Drag {
    /// 見出しの帯をつかんでウィンドウを動かしている
    Move {
        pointer: (i32, i32),
        rect: ScreenRect,
    },
    /// 枠をつかんで大きさを変えている
    Resize {
        edge: Edge,
        pointer: (i32, i32),
        rect: ScreenRect,
    },
}

/// ウィンドウと，GTK から呼ばれる関数が使う状態
struct Inner {
    popup: Popup,
    /// ウィンドウの位置と大きさ(画面のピクセル)．動かす・大きさを変えるたびに自分で覚える(GTK に尋ねると，頼んだ変更がまだ届いていないことがある)
    rect: Cell<ScreenRect>,
    drag: Cell<Option<Drag>>,
    /// 認識を始める時計の番号．時計を止める・掛け直すたびに進め，古い時計が鳴っても何もしない
    timer: Cell<u64>,
    cursor: Cell<Cursor>,
}

/// フォーカスを奪わない手書きのウィンドウ．書いても押しても動かしても大きさを変えても，入力先のアプリからフォーカスを移さない
pub struct Window {
    inner: Rc<Inner>,
}

/// 画面の倍率(整数)と文字の倍率(デスクトップの拡大の設定)の大きい方．候補のウィンドウ・パレットと同じ
fn scale_of(factor: i32) -> f32 {
    (factor as f32).max(gtk::appearance().text_scale)
}

fn edge_cursor(edge: Edge) -> Cursor {
    match edge {
        Edge::Left | Edge::Right => Cursor::ResizeHorizontal,
        Edge::Top | Edge::Bottom => Cursor::ResizeVertical,
        Edge::TopLeft | Edge::BottomRight => Cursor::ResizeDiagonalDown,
        Edge::TopRight | Edge::BottomLeft => Cursor::ResizeDiagonalUp,
    }
}

/// edge をつかんで (dx, dy) だけ動かしたときのウィンドウ．minimum(幅と高さ)より小さくしない．つかんでいない側の辺は動かさない
fn resized(rect: ScreenRect, edge: Edge, dx: i32, dy: i32, minimum: (i32, i32)) -> ScreenRect {
    let (left, right) = match edge {
        Edge::Left | Edge::TopLeft | Edge::BottomLeft => (true, false),
        Edge::Right | Edge::TopRight | Edge::BottomRight => (false, true),
        Edge::Top | Edge::Bottom => (false, false),
    };
    let (top, bottom) = match edge {
        Edge::Top | Edge::TopLeft | Edge::TopRight => (true, false),
        Edge::Bottom | Edge::BottomLeft | Edge::BottomRight => (false, true),
        Edge::Left | Edge::Right => (false, false),
    };
    let mut next = rect;
    if left {
        next.width = (rect.width - dx).max(minimum.0);
        next.x = rect.x + rect.width - next.width;
    } else if right {
        next.width = (rect.width + dx).max(minimum.0);
    }
    if top {
        next.height = (rect.height - dy).max(minimum.1);
        next.y = rect.y + rect.height - next.height;
    } else if bottom {
        next.height = (rect.height + dy).max(minimum.1);
    }
    next
}

impl Inner {
    fn scale(&self) -> f32 {
        scale_of(self.popup.scale_factor())
    }

    /// ウィンドウの中のデバイスのピクセルを論理ピクセルにする
    fn logical(&self, x: i32, y: i32) -> (f32, f32) {
        let scale = self.scale();
        (x as f32 / scale, y as f32 / scale)
    }

    fn set_cursor(&self, cursor: Cursor) {
        if self.cursor.replace(cursor) != cursor {
            self.popup.set_cursor(cursor);
        }
    }

    fn place(&self, rect: ScreenRect) {
        self.rect.set(rect);
        self.popup.show_at(rect);
    }

    fn pressed(&self, x: i32, y: i32) {
        let (x, y) = self.logical(x, y);
        let grabbed = match hit(x, y) {
            Hit::Title => Some(None),
            Hit::Edge(edge) => Some(Some(edge)),
            _ => None,
        };
        let Some(edge) = grabbed else {
            send(&Event::Press(x, y));
            return;
        };
        // 動かす量は画面の上のポインタの位置から求める(ウィンドウの中の位置は，ウィンドウが動くと一緒に変わってしまう)
        let Some(pointer) = gtk::pointer_position() else {
            return;
        };
        let rect = self.rect.get();
        self.drag.set(Some(match edge {
            Some(edge) => Drag::Resize {
                edge,
                pointer,
                rect,
            },
            None => Drag::Move { pointer, rect },
        }));
    }

    fn moved(&self, x: i32, y: i32) {
        let Some(drag) = self.drag.get() else {
            let (x, y) = self.logical(x, y);
            self.set_cursor(match hit(x, y) {
                Hit::Edge(edge) => edge_cursor(edge),
                _ => Cursor::Default,
            });
            send(&Event::Move(x, y));
            return;
        };
        let Some(now) = gtk::pointer_position() else {
            return;
        };
        match drag {
            Drag::Move { pointer, rect } => {
                self.place(ScreenRect {
                    x: rect.x + now.0 - pointer.0,
                    y: rect.y + now.1 - pointer.1,
                    ..rect
                });
            }
            Drag::Resize {
                edge,
                pointer,
                rect,
            } => {
                let scale = self.scale();
                let (width, height) = minimum_size();
                let minimum = (
                    (width * scale).round() as i32,
                    (height * scale).round() as i32,
                );
                let next = resized(rect, edge, now.0 - pointer.0, now.1 - pointer.1, minimum);
                if next != self.rect.get() {
                    self.place(next);
                    send(&Event::Resized);
                }
            }
        }
    }

    fn released(&self, x: i32, y: i32) {
        if self.drag.take().is_some() {
            return;
        }
        let (x, y) = self.logical(x, y);
        send(&Event::Release(x, y));
    }
}

impl Window {
    pub fn create(handlers: Handlers) -> Result<Self, linux_ui::cairo::Error> {
        let _ = HANDLERS.set(handlers);
        let popup = Popup::new().ok_or(linux_ui::cairo::Error)?;
        let inner = Rc::new(Inner {
            popup,
            rect: Cell::new(ScreenRect {
                x: 0,
                y: 0,
                width: 1,
                height: 1,
            }),
            drag: Cell::new(None),
            timer: Cell::new(0),
            cursor: Cell::new(Cursor::Default),
        });
        // GTK から呼ばれる関数はウィンドウ(Popup)が持つ．ウィンドウを持つ Inner を強く持たせると輪になるので，弱い参照で持たせる
        let weak = Rc::downgrade(&inner);
        inner.popup.on_press(move |x, y| {
            if let Some(inner) = weak.upgrade() {
                inner.pressed(x, y);
            }
        });
        let weak = Rc::downgrade(&inner);
        inner.popup.on_release(move |x, y| {
            if let Some(inner) = weak.upgrade() {
                inner.released(x, y);
            }
        });
        let weak = Rc::downgrade(&inner);
        inner.popup.on_pointer(move |event| {
            let Some(inner) = weak.upgrade() else {
                return;
            };
            match event {
                PointerEvent::Move(x, y) => inner.moved(x, y),
                // つかんで動かしているあいだは，ポインタがウィンドウの外へ先に出ることがある
                PointerEvent::Leave => {
                    if inner.drag.get().is_none() {
                        send(&Event::Leave);
                    }
                }
                PointerEvent::Wheel(delta) => send(&Event::Wheel { delta }),
            }
        });
        Ok(Self { inner })
    }

    /// 描く層に渡す描き先
    pub fn surface(&self) -> &Popup {
        &self.inner.popup
    }

    pub fn notifier(&self) -> Notifier {
        Notifier {
            notifier: gtk::Notifier::new(recognized),
        }
    }

    /// Windows では枠線と影をダークかライトに合わせる．Linux のウィンドウは枠も自分で描くので，何もしない
    pub fn set_dark(&self, _dark: bool) {}

    pub fn scale(&self) -> f32 {
        self.inner.scale()
    }

    /// ウィンドウの中の大きさ(論理ピクセル)
    pub fn size(&self) -> (f32, f32) {
        let rect = self.inner.rect.get();
        let scale = self.scale();
        (rect.width as f32 / scale, rect.height as f32 / scale)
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

    /// Windows では置く先の画面の DPI に合わせるために先に動かす．Linux の倍率は画面によらないので，何もしない
    pub fn move_to(&self, _x: i32, _y: i32) {}

    pub fn show_at(&self, x: i32, y: i32, width: i32, height: i32) {
        self.inner.drag.set(None);
        self.inner.place(ScreenRect {
            x,
            y,
            width: width.max(1),
            height: height.max(1),
        });
    }

    pub fn hide(&self) {
        self.stop_timer();
        self.inner.drag.set(None);
        self.inner.popup.hide();
    }

    /// milliseconds のあとに 1 度だけ Event::RecognizeNow を送る．前に掛けた時計は止める
    pub fn start_timer(&self, milliseconds: u32) {
        let id = self.inner.timer.get().wrapping_add(1);
        self.inner.timer.set(id);
        let weak = Rc::downgrade(&self.inner);
        runtime::after(milliseconds.max(1), move || {
            if weak.upgrade().is_some_and(|inner| inner.timer.get() == id) {
                send(&Event::RecognizeNow);
            }
        });
    }

    pub fn stop_timer(&self) {
        self.inner.timer.set(self.inner.timer.get().wrapping_add(1));
    }

    /// Windows では押したままウィンドウの外へ出てもマウスを受け続けるようにする．X は押したボタンを離すまでこのウィンドウに届けるので，何もしない
    pub fn capture(&self) {}

    pub fn release(&self) {}
}

#[cfg(test)]
mod tests {
    use super::*;

    const RECT: ScreenRect = ScreenRect {
        x: 100,
        y: 200,
        width: 300,
        height: 400,
    };
    const MINIMUM: (i32, i32) = (280, 360);

    #[test]
    fn 右下の角をつかむと左上を動かさずに広げる() {
        let next = resized(RECT, Edge::BottomRight, 20, 30, MINIMUM);
        assert_eq!(
            (next.x, next.y, next.width, next.height),
            (100, 200, 320, 430)
        );
    }

    #[test]
    fn 左上の角をつかむと右下を動かさずに広げる() {
        let next = resized(RECT, Edge::TopLeft, -20, -30, MINIMUM);
        assert_eq!(
            (next.x, next.y, next.width, next.height),
            (80, 170, 320, 430)
        );
        assert_eq!(next.x + next.width, RECT.x + RECT.width);
        assert_eq!(next.y + next.height, RECT.y + RECT.height);
    }

    #[test]
    fn いちばん小さい大きさより小さくせず_つかんでいない辺は動かさない() {
        let next = resized(RECT, Edge::Left, 500, 0, MINIMUM);
        assert_eq!((next.width, next.height), (280, 400));
        assert_eq!(next.x + next.width, RECT.x + RECT.width);
        let next = resized(RECT, Edge::Bottom, 50, -500, MINIMUM);
        assert_eq!(
            (next.x, next.y, next.width, next.height),
            (100, 200, 300, 360)
        );
    }
}
