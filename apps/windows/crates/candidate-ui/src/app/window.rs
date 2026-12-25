use super::placement::{beside, clear_of, position, Edges, Placed, Side};
use super::render::{Renderer, TextMeasure};
use crate::scene::Scene;
use crate::theme::Color;
use ipc::Rect;
use std::sync::OnceLock;
use windows::Win32::Foundation::{CloseHandle, GetLastError, ERROR_ALREADY_EXISTS, HANDLE};
use windows::Win32::Foundation::{COLORREF, HWND, LPARAM, LRESULT, RECT, WPARAM};
use windows::Win32::Graphics::Direct2D::Common::{
    D2D1_ALPHA_MODE_PREMULTIPLIED, D2D1_PIXEL_FORMAT, D2D_SIZE_U,
};
use windows::Win32::Graphics::Direct2D::{
    ID2D1HwndRenderTarget, D2D1_HWND_RENDER_TARGET_PROPERTIES, D2D1_PRESENT_OPTIONS_IMMEDIATELY,
    D2D1_RENDER_TARGET_PROPERTIES,
};
use windows::Win32::Graphics::Dwm::{
    DwmExtendFrameIntoClientArea, DwmSetWindowAttribute, DWMSBT_NONE, DWMSBT_TRANSIENTWINDOW,
    DWMWA_BORDER_COLOR, DWMWA_COLOR_NONE, DWMWA_SYSTEMBACKDROP_TYPE, DWMWA_USE_IMMERSIVE_DARK_MODE,
    DWMWA_WINDOW_CORNER_PREFERENCE, DWMWCP_DONOTROUND, DWMWCP_ROUND, DWMWINDOWATTRIBUTE,
};
use windows::Win32::Graphics::Dxgi::Common::DXGI_FORMAT_B8G8R8A8_UNORM;
use windows::Win32::Graphics::Gdi::{
    BeginPaint, EndPaint, GetMonitorInfoW, MonitorFromRect, MONITORINFO, MONITOR_DEFAULTTONEAREST,
    PAINTSTRUCT,
};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::System::Threading::CreateMutexW;
use windows::Win32::UI::Accessibility::{
    NotificationKind_ActionCompleted, NotificationProcessing_ImportantMostRecent,
    UiaHostProviderFromHwnd, UiaRaiseNotificationEvent,
};
use windows::Win32::UI::Controls::MARGINS;
use windows::Win32::UI::HiDpi::{
    GetDpiForWindow, SetProcessDpiAwarenessContext, DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2,
};
use windows::Win32::UI::WindowsAndMessaging::{
    CreateWindowExW, DefWindowProcW, DispatchMessageW, GetMessageW, GetWindowLongPtrW, KillTimer,
    LoadCursorW, PostMessageW, RegisterClassExW, SetTimer, SetWindowLongPtrW, SetWindowPos,
    ShowWindow, TranslateMessage, CS_DROPSHADOW, GWLP_USERDATA, HTTRANSPARENT, HWND_TOPMOST,
    IDC_ARROW, MA_NOACTIVATE, MSG, SWP_NOACTIVATE, SWP_NOMOVE, SWP_NOREDRAW, SWP_NOSIZE,
    SWP_NOZORDER, SWP_SHOWWINDOW, SW_HIDE, WM_APP, WM_DWMCOLORIZATIONCOLORCHANGED, WM_LBUTTONDOWN,
    WM_MOUSEACTIVATE, WM_NCHITTEST, WM_PAINT, WM_SETTINGCHANGE, WM_SYSCOLORCHANGE, WM_THEMECHANGED,
    WM_TIMER, WNDCLASSEXW, WNDCLASS_STYLES, WS_EX_NOACTIVATE, WS_EX_TOOLWINDOW, WS_EX_TOPMOST,
    WS_POPUP,
};
use windows_core::{w, Result, BOOL, BSTR, PCWSTR};

const WM_INBOX: u32 = WM_APP + 1;
const BASE_DPI: f32 = 96.0;
/// 読み上げの種類の名前．同じ名前の読み上げは新しいものが前のものを置き換える
const ANNOUNCEMENT_ID: &str = "hajime.candidate";
/// 押しても受けず，下のウィンドウに通すウィンドウの印(GWLP_USERDATA)
const CLICK_THROUGH: isize = 1;

/// 時計の種類
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Timer {
    /// モード表示を出しておく時間
    Mode = 1,
    /// フェード(出し始めの濃さ・モード表示を消す)の 1 フレーム
    Fade = 2,
    /// ウィンドウの大きさの動きと，あとから届いた中身の重ね変わりの 1 フレーム
    Motion = 3,
    /// 押し続けて出すキーの案内のために，修飾キーの状態を読む 1 フレーム(案内を押し続けて出す分岐図を出しているあいだだけ)
    Hold = 4,
    /// 入力中の読みのウィンドウを出す・消すときの濃さの 1 フレーム
    Reading = 5,
    /// 分岐図で小さくなった枝を保つ時間が過ぎるのを待つ(縮め始める時刻に 1 回)
    Shrink = 6,
}

/// 押している修飾キー(Shift・Ctrl・Alt)を読む．押し続けて出すキーの案内に使う．
/// 読むのはこの 3 つだけ(案内の出し分けに要るのは修飾キーだけで，文字のキーを読むと入力の内容が分かってしまうため)．
/// 読んだ状態はログにも通信にも出さない．管理者として動いているアプリが前面のときは読めないことがあり(UIPI)，そのときは案内が出ないだけ
pub fn held_modifiers() -> crate::scene::Held {
    use windows::Win32::UI::Input::KeyboardAndMouse::{
        GetAsyncKeyState, VIRTUAL_KEY, VK_CONTROL, VK_MENU, VK_SHIFT,
    };
    // 最上位のビットが立っていれば押している
    let down = |key: VIRTUAL_KEY| unsafe { GetAsyncKeyState(i32::from(key.0)) } < 0;
    crate::scene::Held {
        shift: down(VK_SHIFT),
        control: down(VK_CONTROL),
        alt: down(VK_MENU),
    }
}

struct Callbacks {
    inbox: fn(),
    timer: fn(Timer),
    paint: fn(),
    /// ウィンドウの中を押した(ウィンドウの中のピクセルの座標)
    click: fn(i32, i32),
    /// OS の外観やアニメーション効果の設定が変わった
    settings: fn(),
}

static CALLBACKS: OnceLock<Callbacks> = OnceLock::new();

pub fn set_callbacks(
    inbox: fn(),
    timer: fn(Timer),
    paint: fn(),
    click: fn(i32, i32),
    settings: fn(),
) {
    let _ = CALLBACKS.set(Callbacks {
        click,
        inbox,
        timer,
        paint,
        settings,
    });
}

/// ウィンドウの種類の名前(ウィンドウクラス)
pub type Class = PCWSTR;

pub mod class {
    use windows_core::{w, PCWSTR};

    pub const CANDIDATE: PCWSTR = w!("hajime.candidate");
    pub const CANDIDATE_GLASS: PCWSTR = w!("hajime.candidate.glass");
    pub const PREDICTION: PCWSTR = w!("hajime.prediction");
    pub const PREDICTION_GLASS: PCWSTR = w!("hajime.prediction.glass");
    pub const MEANING: PCWSTR = w!("hajime.meaning");
    pub const READING: PCWSTR = w!("hajime.reading");
    pub const READING_GLASS: PCWSTR = w!("hajime.reading.glass");
}

pub struct Window {
    hwnd: HWND,
    target: Option<ID2D1HwndRenderTarget>,
    /// 出しているウィンドウを入力位置の上と下のどちらに置いたか．出しているあいだは同じ側に置き続ける
    /// (打つたびにウィンドウが上下に跳ねないように．macOS の PanelPlacement と同じ)
    side: std::cell::Cell<Option<Side>>,
    /// 候補を選んでいるときに置いたウィンドウ．続けて選んでいるあいだは，候補が並び始める辺をこのウィンドウから動かさない
    held: std::cell::Cell<Option<Placed>>,
    /// 最後に DWM に書いた背景と角と枠線(backdrop・dark・枠線の色)と，書いたときの OS の設定の世代．
    /// どれも同じなら書き直さない(OS の設定が変わったら書き直す)
    chrome: std::cell::Cell<Option<(bool, bool, COLORREF, u64)>>,
    /// 最後に置いた本体の枠(画面のピクセル)．隠したら None．語の意味の吹き出しを候補のウィンドウの横に置くのと，読みのウィンドウをほかのウィンドウに重ねずに置くのに使う
    body: std::cell::Cell<Option<Edges>>,
    /// 最後に SetWindowPos で出したウィンドウの位置と大きさ(画面のピクセル)．隠したら None．
    /// 同じ位置と大きさで出しているあいだは置き直さない(置き直すたびに DWM がウィンドウを合成し直し，ちらつくため)
    shown: std::cell::Cell<Option<RECT>>,
}

pub struct Notifier {
    hwnd: isize,
}

impl Notifier {
    pub fn notify(&self) {
        // SAFETY: ウィンドウが無くなっていれば PostMessageW が失敗を返すだけ
        let _ = unsafe {
            PostMessageW(
                Some(HWND(self.hwnd as *mut _)),
                WM_INBOX,
                WPARAM(0),
                LPARAM(0),
            )
        };
    }
}

pub fn make_dpi_aware() {
    // SAFETY: 引数は定数
    let _ = unsafe { SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2) };
}

/// 同じログオンのセッションで候補ウィンドウを 1 つだけ動かす印(名前付きのミューテックス)．
/// エンジンは候補ウィンドウを起動し，新しくつないできた候補ウィンドウに切り替えて前の接続を閉じる．
/// エンジンが起動し直すなどで候補ウィンドウが 2 つ動くと，毎秒つなぎ直すたびに互いの接続を閉じ，出している候補が消える．
/// すでにほかの候補ウィンドウが動いていれば None(このプロセスは終わる)．返した印はプロセスが終わるまで持つ
pub fn single_instance() -> Option<HANDLE> {
    // SAFETY: 名前は定数．ハンドルはプロセスが終わるまで持つ(OS が閉じる)
    unsafe {
        let handle = CreateMutexW(None, false, w!(r"Local\hajime.candidate-ui")).ok()?;
        if GetLastError() == ERROR_ALREADY_EXISTS {
            let _ = CloseHandle(handle);
            return None;
        }
        Some(handle)
    }
}

pub fn run_message_loop() {
    let mut message = MSG::default();
    // SAFETY: message はこのスレッドの MSG
    while unsafe { GetMessageW(&mut message, None, 0, 0) }.as_bool() {
        // SAFETY: GetMessageW が書いた MSG
        unsafe {
            let _ = TranslateMessage(&message);
            DispatchMessageW(&message);
        }
    }
}

/// DWM の属性を書く．書けたら true
fn set_attribute<T>(hwnd: HWND, attribute: DWMWINDOWATTRIBUTE, value: &T) -> bool {
    // SAFETY: value は size_of::<T>() バイトの読める値
    unsafe {
        DwmSetWindowAttribute(
            hwnd,
            attribute,
            value as *const T as *const _,
            std::mem::size_of::<T>() as u32,
        )
    }
    .is_ok()
}

fn colorref(color: Color) -> COLORREF {
    let channel = |value: f32| (value.clamp(0.0, 1.0) * 255.0).round() as u32;
    COLORREF(channel(color.red) | channel(color.green) << 8 | channel(color.blue) << 16)
}

impl Window {
    /// class はウィンドウの種類の名前．shadow なら OS がウィンドウの影を付ける(すりガラスの背景のウィンドウ)
    pub fn create(class: Class, shadow: bool) -> Result<Self> {
        // SAFETY: 自分のプロセスのモジュール
        let instance = unsafe { GetModuleHandleW(None)? };
        let description = WNDCLASSEXW {
            cbSize: std::mem::size_of::<WNDCLASSEXW>() as u32,
            style: if shadow {
                CS_DROPSHADOW
            } else {
                WNDCLASS_STYLES(0)
            },
            lpfnWndProc: Some(procedure),
            hInstance: instance.into(),
            lpszClassName: class,
            // 矢印にする．決めないとウィンドウの上で前のカーソル(読み込み中の形など)が残る
            // SAFETY: OS の標準のカーソルを読むだけ
            hCursor: unsafe { LoadCursorW(None, IDC_ARROW) }.unwrap_or_default(),
            ..Default::default()
        };
        // SAFETY: description は有効な WNDCLASSEXW
        unsafe { RegisterClassExW(&description) };
        // SAFETY: 登録したウィンドウの種類で作る
        let hwnd = unsafe {
            CreateWindowExW(
                WS_EX_TOOLWINDOW | WS_EX_TOPMOST | WS_EX_NOACTIVATE,
                class,
                PCWSTR::null(),
                WS_POPUP,
                0,
                0,
                1,
                1,
                None,
                None,
                Some(instance.into()),
                None,
            )?
        };
        // ウィンドウの全体を DWM の合成に任せ，描かなかったところ(角丸の外・影の外)を透けさせる
        let margins = MARGINS {
            cxLeftWidth: -1,
            cxRightWidth: -1,
            cyTopHeight: -1,
            cyBottomHeight: -1,
        };
        // SAFETY: hwnd は作ったばかりのウィンドウ
        let _ = unsafe { DwmExtendFrameIntoClientArea(hwnd, &margins) };
        Ok(Self {
            hwnd,
            target: None,
            side: std::cell::Cell::new(None),
            held: std::cell::Cell::new(None),
            chrome: std::cell::Cell::new(None),
            body: std::cell::Cell::new(None),
            shown: std::cell::Cell::new(None),
        })
    }

    pub fn notifier(&self) -> Notifier {
        Notifier {
            hwnd: self.hwnd.0 as isize,
        }
    }

    pub fn scale(&self) -> f32 {
        // SAFETY: hwnd はこのウィンドウ
        let dpi = unsafe { GetDpiForWindow(self.hwnd) };
        if dpi == 0 {
            1.0
        } else {
            dpi as f32 / BASE_DPI
        }
    }

    /// 出す前に，置く先(anchor のある画面)の拡大率に合わせるため，見せずにそこへ動かす．
    /// ウィンドウの拡大率は今ある画面のものなので，動かさずに尋ねると，前に出した画面の拡大率で大きさを決めてしまう
    pub fn approach(&self, anchor: &Rect) {
        if self.shown.get().is_some() {
            return;
        }
        // SAFETY: 自分のウィンドウを動かすだけ．見せない・大きさと重なりの順は変えない・前面のアプリは変えない
        let _ = unsafe {
            SetWindowPos(
                self.hwnd,
                None,
                anchor.x,
                anchor.y,
                0,
                0,
                SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOZORDER,
            )
        };
    }

    /// 背景をすりガラス(Windows 11 の DWM の背景)にできるか確かめる
    pub fn supports_backdrop(&self) -> bool {
        let supported = set_attribute(
            self.hwnd,
            DWMWA_SYSTEMBACKDROP_TYPE,
            &DWMSBT_TRANSIENTWINDOW,
        );
        let _ = set_attribute(self.hwnd, DWMWA_SYSTEMBACKDROP_TYPE, &DWMSBT_NONE);
        supported
    }

    /// ウィンドウの背景と角と枠線．backdrop なら背景をすりガラスにして角を OS の丸みで丸め，枠線を border の色で OS に描かせる．
    /// そうでなければ OS は何も描かず，角丸の形も影も中身の側(scene)が描く
    pub fn set_chrome(&self, backdrop: bool, dark: bool, border: Color) {
        // 打つたびやアニメーションのフレームごとに同じ値を DWM に書き直さない
        let chrome = (
            backdrop,
            dark,
            colorref(border),
            super::system::settings_generation(),
        );
        if self.chrome.get() == Some(chrome) {
            return;
        }
        self.chrome.set(Some(chrome));
        let dark = BOOL::from(dark);
        let _ = set_attribute(self.hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE, &dark);
        if backdrop {
            let _ = set_attribute(
                self.hwnd,
                DWMWA_SYSTEMBACKDROP_TYPE,
                &DWMSBT_TRANSIENTWINDOW,
            );
            let _ = set_attribute(self.hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, &DWMWCP_ROUND);
            let _ = set_attribute(self.hwnd, DWMWA_BORDER_COLOR, &colorref(border));
        } else {
            let _ = set_attribute(self.hwnd, DWMWA_SYSTEMBACKDROP_TYPE, &DWMSBT_NONE);
            let _ = set_attribute(
                self.hwnd,
                DWMWA_WINDOW_CORNER_PREFERENCE,
                &DWMWCP_DONOTROUND,
            );
            let _ = set_attribute(self.hwnd, DWMWA_BORDER_COLOR, &COLORREF(DWMWA_COLOR_NONE));
        }
    }

    pub fn start_timer(&self, timer: Timer, milliseconds: u32) {
        // SAFETY: hwnd はこのウィンドウ
        unsafe {
            let _ = KillTimer(Some(self.hwnd), timer as usize);
            SetTimer(Some(self.hwnd), timer as usize, milliseconds.max(1), None);
        }
    }

    pub fn stop_timer(&self, timer: Timer) {
        // SAFETY: hwnd はこのウィンドウ
        let _ = unsafe { KillTimer(Some(self.hwnd), timer as usize) };
    }

    /// このウィンドウを押しても受けず，下のウィンドウ(入力先のアプリ)に通す．予測のウィンドウと読みのウィンドウに使う(押した位置を候補のウィンドウのものと取り違えないため)
    pub fn pass_clicks_through(&self) {
        // SAFETY: hwnd はこのウィンドウ．ウィンドウの利用者用の値に印を書くだけ
        unsafe { SetWindowLongPtrW(self.hwnd, GWLP_USERDATA, CLICK_THROUGH) };
    }

    /// ウィンドウを入力位置の上に置いているか(出していない・下に置いているなら false)．予測のウィンドウを候補のウィンドウに重ねずに置くのに使う
    pub fn is_placed_above(&self) -> bool {
        self.side.get() == Some(Side::Above)
    }

    /// 本体(scene.body)を anchor(組み立て中の文字)の右端のすぐ右に，縦の中央をそろえて置く．予測のウィンドウに使う．
    /// gap は組み立て中の文字とのあいだ(論理ピクセル)．候補のウィンドウの側(candidates_above なら上，ほかは下)へは，
    /// 行と候補のウィンドウのあいだ(candidate_gap)までしか出さない．画面の右に入らなければ，組み立て中の文字に重ねず行の外に置く(beside)
    pub fn place_beside(
        &self,
        anchor: &Rect,
        scene: &Scene,
        gap: f32,
        candidates_above: bool,
        candidate_gap: i32,
    ) {
        self.approach(anchor);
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
        self.approach(line);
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
        self.approach(anchor);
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

    /// ナレーターに text を読み上げてもらう．前の読み上げを打ち切り，今の選択を読む
    pub fn announce(&self, text: &str) {
        // SAFETY: hwnd はこのウィンドウ．OS がウィンドウに対応する UI オートメーションの要素を返す
        let Ok(provider) = (unsafe { UiaHostProviderFromHwnd(self.hwnd) }) else {
            return;
        };
        // SAFETY: provider と文字列は呼び出しのあいだ有効
        let _ = unsafe {
            UiaRaiseNotificationEvent(
                &provider,
                NotificationKind_ActionCompleted,
                NotificationProcessing_ImportantMostRecent,
                &BSTR::from(text),
                &BSTR::from(ANNOUNCEMENT_ID),
            )
        };
    }

    /// 最後に置いた本体の枠と，それがある画面の使える範囲(どちらも画面のピクセル)．出していなければ None
    pub fn body_and_work_area(&self) -> Option<(Edges, Edges)> {
        let body = self.body.get()?;
        Some((body, work_area(&body)))
    }

    /// 本体(scene.body)の左上を画面の (x, y)(ピクセル)に置いて出す．語の意味の吹き出しに使う．
    /// scale は (x, y) を決めた拡大率(候補のウィンドウの拡大率)．このウィンドウの拡大率は，隠れているあいだ前にいた画面のままのことがあるので使わない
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
        if self.shown.get().is_none() {
            return;
        }
        // SAFETY: hwnd はこのウィンドウ
        let _ = unsafe {
            SetWindowPos(
                self.hwnd,
                Some(HWND_TOPMOST),
                0,
                0,
                0,
                0,
                SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOREDRAW,
            )
        };
    }

    /// ウィンドウを (x, y) に width × height で出す(画面のピクセル)．前と同じ位置と大きさで出していれば何もしない．
    /// 置き直した(SetWindowPos で一番手前に出した)なら true
    fn show_at(&self, x: i32, y: i32, width: i32, height: i32) -> bool {
        let rect = RECT {
            left: x,
            top: y,
            right: x + width,
            bottom: y + height,
        };
        if self.shown.get() == Some(rect) {
            return false;
        }
        self.shown.set(Some(rect));
        // SAFETY: hwnd はこのウィンドウ
        let _ = unsafe {
            SetWindowPos(
                self.hwnd,
                Some(HWND_TOPMOST),
                x,
                y,
                width,
                height,
                SWP_NOACTIVATE | SWP_SHOWWINDOW,
            )
        };
        true
    }

    pub fn hide(&self) {
        self.side.set(None);
        self.held.set(None);
        self.body.set(None);
        self.shown.set(None);
        // SAFETY: hwnd はこのウィンドウ
        let _ = unsafe { ShowWindow(self.hwnd, SW_HIDE) };
    }

    fn target(
        &mut self,
        renderer: &Renderer,
        width: u32,
        height: u32,
    ) -> Result<ID2D1HwndRenderTarget> {
        let size = D2D_SIZE_U { width, height };
        if let Some(target) = &self.target {
            // SAFETY: target はこのウィンドウの描き先
            unsafe { target.Resize(&size)? };
            return Ok(target.clone());
        }
        let properties = D2D1_RENDER_TARGET_PROPERTIES {
            pixelFormat: D2D1_PIXEL_FORMAT {
                format: DXGI_FORMAT_B8G8R8A8_UNORM,
                alphaMode: D2D1_ALPHA_MODE_PREMULTIPLIED,
            },
            ..Default::default()
        };
        // SAFETY: properties は呼び出しのあいだ有効
        let target = unsafe {
            renderer.factory().CreateHwndRenderTarget(
                &properties,
                &D2D1_HWND_RENDER_TARGET_PROPERTIES {
                    hwnd: self.hwnd,
                    pixelSize: size,
                    // 画面の更新を待たずに EndDraw から戻る(打つたびにウィンドウのスレッドが 1 フレーム止まらないように)．
                    // ウィンドウは DWM が合成するので，待たなくても画像が裂けることはない
                    presentOptions: D2D1_PRESENT_OPTIONS_IMMEDIATELY,
                },
            )?
        };
        self.target = Some(target.clone());
        Ok(target)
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
        let width = ((scene.width * scale).ceil() as u32).max(1);
        let height = ((scene.height * scale).ceil() as u32).max(1);
        let target = self.target(renderer, width, height)?;
        // SAFETY: target はこのウィンドウの描き先
        unsafe {
            target.SetDpi(BASE_DPI * scale, BASE_DPI * scale);
            target.BeginDraw();
        }
        let painted = match below {
            Some((under, strength)) => renderer
                .paint(&target, under, measure, scale, opacity)
                .and_then(|()| {
                    renderer.paint_over(&target, scene, measure, scale, opacity * strength)
                }),
            None => renderer.paint(&target, scene, measure, scale, opacity),
        };
        // SAFETY: BeginDraw と対にする
        let ended = unsafe { target.EndDraw(None, None) };
        if ended.is_err() {
            // 描き先が使えなくなった(画面の設定が変わったなど)．次に作り直す
            self.target = None;
        }
        painted.and(ended)
    }
}

/// anchor のある画面の，タスクバーを除いた広さ．分からなければ十分に広い範囲
fn work_area(anchor: &Edges) -> Edges {
    let anchor = RECT {
        left: anchor.left,
        top: anchor.top,
        right: anchor.right,
        bottom: anchor.bottom,
    };
    // SAFETY: anchor は有効な RECT
    let monitor = unsafe { MonitorFromRect(&anchor, MONITOR_DEFAULTTONEAREST) };
    let mut info = MONITORINFO {
        cbSize: std::mem::size_of::<MONITORINFO>() as u32,
        ..Default::default()
    };
    // SAFETY: info は cbSize を入れた MONITORINFO
    if unsafe { GetMonitorInfoW(monitor, &mut info) }.as_bool() {
        Edges {
            left: info.rcWork.left,
            top: info.rcWork.top,
            right: info.rcWork.right,
            bottom: info.rcWork.bottom,
        }
    } else {
        Edges::UNBOUNDED
    }
}

unsafe extern "system" fn procedure(
    hwnd: HWND,
    message: u32,
    wparam: WPARAM,
    lparam: LPARAM,
) -> LRESULT {
    let handled = std::panic::catch_unwind(|| match message {
        WM_INBOX => {
            if let Some(callbacks) = CALLBACKS.get() {
                (callbacks.inbox)();
            }
            Some(LRESULT(0))
        }
        WM_TIMER => {
            let timer = match wparam.0 {
                id if id == Timer::Mode as usize => Some(Timer::Mode),
                id if id == Timer::Fade as usize => Some(Timer::Fade),
                id if id == Timer::Motion as usize => Some(Timer::Motion),
                id if id == Timer::Hold as usize => Some(Timer::Hold),
                id if id == Timer::Reading as usize => Some(Timer::Reading),
                id if id == Timer::Shrink as usize => Some(Timer::Shrink),
                _ => None,
            };
            let callbacks = CALLBACKS.get();
            match (timer, callbacks) {
                (Some(timer), Some(callbacks)) => {
                    (callbacks.timer)(timer);
                    Some(LRESULT(0))
                }
                _ => None,
            }
        }
        WM_PAINT => {
            let mut paint = PAINTSTRUCT::default();
            // SAFETY: WM_PAINT の中で BeginPaint と EndPaint を対にする
            unsafe { BeginPaint(hwnd, &mut paint) };
            if let Some(callbacks) = CALLBACKS.get() {
                (callbacks.paint)();
            }
            // SAFETY: 同上
            let _ = unsafe { EndPaint(hwnd, &paint) };
            Some(LRESULT(0))
        }
        // OS の外観(ライト・ダーク・アクセントカラー・ハイコントラスト)やアニメーション効果の設定が変わった．
        // 覚えた設定を読み直させ，処理は DefWindowProcW にも任せる
        WM_SETTINGCHANGE | WM_THEMECHANGED | WM_SYSCOLORCHANGE | WM_DWMCOLORIZATIONCOLORCHANGED => {
            super::system::settings_changed();
            // 次のキーを待たずに，今の外観で描き直させる
            if let Some(callbacks) = CALLBACKS.get() {
                (callbacks.settings)();
            }
            None
        }
        WM_MOUSEACTIVATE => Some(LRESULT(MA_NOACTIVATE as isize)),
        // 押しても受けないウィンドウ(予測のウィンドウ)は，押した位置を下のウィンドウに通す
        // SAFETY: hwnd はこの手続きを持つウィンドウ
        WM_NCHITTEST if unsafe { GetWindowLongPtrW(hwnd, GWLP_USERDATA) } == CLICK_THROUGH => {
            Some(LRESULT(HTTRANSPARENT as isize))
        }
        // 候補を押して選ぶ．ウィンドウは前に出ない(WM_MOUSEACTIVATE で MA_NOACTIVATE)ので，入力先のアプリはフォーカスを持ったまま
        WM_LBUTTONDOWN => {
            let x = (lparam.0 & 0xFFFF) as u16 as i16 as i32;
            let y = ((lparam.0 >> 16) & 0xFFFF) as u16 as i16 as i32;
            if let Some(callbacks) = CALLBACKS.get() {
                (callbacks.click)(x, y);
            }
            Some(LRESULT(0))
        }
        _ => None,
    });
    match handled {
        Ok(Some(result)) => result,
        // SAFETY: 受け取った引数をそのまま渡す
        _ => unsafe { DefWindowProcW(hwnd, message, wparam, lparam) },
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn 縁の色は_colorref_の並び() {
        let color = Color {
            red: 1.0,
            green: 0.0,
            blue: 0.5,
            alpha: 1.0,
        };
        assert_eq!(colorref(color), COLORREF(0x80_00_FF));
    }
}
