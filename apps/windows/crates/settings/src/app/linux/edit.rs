#![forbid(unsafe_code)]

//! 文字を打つ欄(Windows は ffi/edit.rs の枠の無い EDIT)．入力メソッド・クリップボード・取り消しのために GTK の欄を枠なしで使い，
//! 枠は親のウィンドウの画像が描く．親への知らせ(WM_COMMAND の EN_CHANGE と WM_FIELD_*)は Windows と同じメッセージにして渡す

use super::draw::UI_FAMILY;
use super::os::{EN_CHANGE, HWND, WM_APP, WM_COMMAND};
use super::win32::{self, Font};
use linux_ui::runtime;
use linux_ui::toplevel::{Entry, FieldEvent, Key};
use std::cell::{Cell, RefCell};

/// 親に届く知らせ: Tab を押した(wparam は Shift を押していれば 1，lparam は欄)
pub const WM_FIELD_TAB: u32 = WM_APP + 1;
/// 親に届く知らせ: Enter を押した(lparam は欄)
pub const WM_FIELD_ENTER: u32 = WM_APP + 2;
/// 親に届く知らせ: フォーカスが入った・出た(wparam は入ったら 1，lparam は欄)
pub const WM_FIELD_FOCUS: u32 = WM_APP + 3;
/// 親に届く知らせ: キーを記録した(lparam は欄)．wparam が 1 なら欄には入れず，押したキーを持っている(take_captured で受け取る)
pub const WM_FIELD_RECORDED: u32 = WM_APP + 4;
/// 親に届く知らせ: Esc を押した(lparam は欄．シート・カスタムテーマの編集の画面と，書き方のチップを閉じる)
pub const WM_FIELD_ESCAPE: u32 = WM_APP + 5;
/// 親に届く知らせ: キーの記録を始めた・やめた(wparam は始めたら 1，lparam は欄)
pub const WM_FIELD_RECORDING: u32 = WM_APP + 6;

/// X11 のキーコードと，キーボードの位置の番号(evdev)の差
const KEYCODE_OFFSET: u16 = 8;
/// USB の LANG1・LANG2 のキー(「かな」「英数」)の位置(evdev の KEY_HANGEUL・KEY_HANJA)と，
/// crate::keys が見分けるスキャンコード(Windows が送る値)
const LANGUAGE_KEYS: [(u16, u16); 2] = [(122, 0xF2), (123, 0xF1)];

/// 欄の文字と背景の色
pub(super) type FieldColors = (tokens::Rgb, tokens::Rgb);

thread_local! {
    /// 案内の文字の色(テーマが変わったら親が変える)
    static PLACEHOLDER: Cell<Option<tokens::Rgb>> = const { Cell::new(None) };
    /// 欄の書体の大きさ(デバイスのピクセル)
    static FONT_HEIGHT: Cell<i32> = const { Cell::new(0) };
    /// 親のウィンドウの手続きが答えた欄の色(color_field)
    static COLORS: Cell<Option<FieldColors>> = const { Cell::new(None) };
    /// 欄の見た目(CSS)を作り直すよう頼んである
    static RESTYLE: Cell<bool> = const { Cell::new(false) };
}

pub fn set_placeholder_color(color: tokens::Rgb) {
    PLACEHOLDER.with(|cell| cell.set(Some(color)));
    restyle();
}

pub(super) fn set_font_height(height: i32) {
    FONT_HEIGHT.with(|cell| cell.set(height));
    restyle();
}

pub(super) fn take_colors() -> Option<FieldColors> {
    COLORS.with(Cell::take)
}

/// 親のウィンドウの手続きが，欄の文字と背景の色を答える(Win32 は描いている途中の DC に色を付ける)
pub fn color_field(_hdc: usize, text: tokens::Rgb, background: tokens::Rgb) {
    COLORS.with(|cell| cell.set(Some((text, background))));
}

fn css_color(color: tokens::Rgb) -> String {
    format!("#{:02x}{:02x}{:02x}", color.red, color.green, color.blue)
}

/// 欄の見た目(色と書体)を作り直すよう頼む．色は親のウィンドウの手続きに聞くので，手続きを返してから(次の輪で)作る
pub(super) fn restyle() {
    if RESTYLE.with(|cell| cell.replace(true)) {
        return;
    }
    runtime::after(0, || {
        RESTYLE.with(|cell| cell.set(false));
        let Some([(text, _), (disabled, _)]) = win32::field_colors() else {
            return;
        };
        let placeholder = PLACEHOLDER.with(Cell::get).unwrap_or(disabled);
        let height = FONT_HEIGHT.with(Cell::get).max(1);
        // 枠・背景・余白を消し，ウィンドウの画像に描いた枠の中に文字だけを重ねる．
        // 欄の大きさは GTK のアプリのピクセルなので，書体の大きさもデバイスのピクセルを画面の倍率で割った値にする
        let scale = win32::field_scale().max(1);
        let css = format!(
            "@define-color placeholder_text_color {placeholder};\n\
             entry.hajime-field {{ background: none; border: none; box-shadow: none; outline: none; \
             border-radius: 0; padding: 0; margin: 0; min-height: 0; min-width: 0; \
             color: {text}; caret-color: {text}; font-family: {family}; font-size: {size}px; }}\n\
             entry.hajime-field:disabled {{ background: none; color: {disabled}; }}\n",
            placeholder = css_color(placeholder),
            text = css_color(text),
            disabled = css_color(disabled),
            family = css_families(),
            size = height / scale,
        );
        runtime::set_stylesheet(&css);
    });
}

/// 画面の文字と同じ書体の並びを，CSS の書き方(名前を引用符で囲む．総称は囲まない)にする
fn css_families() -> String {
    UI_FAMILY
        .split(',')
        .map(str::trim)
        .map(|family| {
            if family.contains(' ') {
                format!("\"{family}\"")
            } else {
                family.to_string()
            }
        })
        .collect::<Vec<_>>()
        .join(", ")
}

/// 欄ごとに持つもの
#[derive(Default)]
struct FieldData {
    placeholder: String,
    /// キーを記録しているときの案内．記録していなければ None
    recording: Option<String>,
    /// 押したらキーを記録し始める欄の案内(キー設定のキーの欄．macOS の KeyField は押して記録する)
    record_on_click: Option<String>,
    /// 記録を始める前の欄の文字．キーを押さずに記録をやめたら戻す(macOS の KeyField は記録をやめても前のキーを残す)
    saved: Option<String>,
    /// 押したキーを欄に入れずに親へ渡す記録か(キー設定の「キーで検索」．欄の文字は記録の前のまま残す)
    capture: bool,
    /// 親へ渡す，押したキーの書き方(capture の記録で押したキー)
    captured: Option<String>,
}

/// 打つ欄(win32.rs の表に入れる)
pub(super) struct Field {
    entry: Entry,
    parent: HWND,
    data: RefCell<FieldData>,
}

impl Field {
    pub(super) fn entry(&self) -> &Entry {
        &self.entry
    }

    pub(super) fn parent(&self) -> HWND {
        self.parent
    }

    pub(super) fn text(&self) -> String {
        self.entry.text()
    }

    pub(super) fn set_text(&self, text: &str) {
        self.entry.set_text(text);
    }

    /// 記録しているあいだは記録の案内，していなければふだんの案内を出す
    fn show_prompt(&self) {
        let data = self.data.borrow();
        self.entry
            .set_placeholder(data.recording.as_deref().unwrap_or(&data.placeholder));
    }
}

/// 親に知らせを置く(手続きの外で受け取らせる)
fn notify_parent(parent: HWND, window: HWND, message: u32, wparam: usize) {
    win32::post(parent, message, wparam, window.0 as isize);
}

/// 枠の無い欄を作る(見えない状態で作る．置くときに見せる)
pub fn create(parent: HWND, id: u16, placeholder: &str, _font: &Font) -> Option<HWND> {
    let window = win32::insert_field(|window| {
        let entry = win32::with_toplevel(parent, |toplevel| {
            Entry::new(toplevel, move |event| handle(parent, window, id, event))
        })
        .flatten()?;
        entry.set_placeholder(placeholder);
        Some(Field {
            entry,
            parent,
            data: RefCell::new(FieldData {
                placeholder: placeholder.to_string(),
                ..Default::default()
            }),
        })
    })?;
    restyle();
    Some(window)
}

/// 文字の数で数えた位置を UTF-16 の位置にする(ウィンドウの手続きは Win32 と同じ UTF-16 の位置で扱う)
fn to_utf16(text: &str, position: usize) -> usize {
    text.chars().take(position).map(char::len_utf16).sum()
}

/// UTF-16 の位置を文字の数で数えた位置にする
fn from_utf16(text: &str, position: usize) -> usize {
    let mut units = 0;
    text.chars()
        .take_while(|character| {
            let before = units < position;
            units += character.len_utf16();
            before
        })
        .count()
}

/// 欄で選んでいる範囲(UTF-16 の位置．入力位置なら空の範囲)．欄にフォーカスが無くても前の範囲を返す
pub fn selection(window: HWND) -> std::ops::Range<usize> {
    win32::with_field(window, |field| {
        let text = field.text();
        let range = field.entry.selection();
        to_utf16(&text, range.start)..to_utf16(&text, range.end)
    })
    .unwrap_or(0..0)
}

/// 欄の range(UTF-16 の位置)を text に置き換え，入力位置をそのあとに置く．欄は変わったことを知らせる(EN_CHANGE)
pub fn replace(window: HWND, range: std::ops::Range<usize>, text: &str) {
    win32::with_field(window, |field| {
        let current = field.text();
        field.entry.replace(
            from_utf16(&current, range.start)..from_utf16(&current, range.end),
            text,
        );
    });
}

/// 欄の文字が変わった．GTK の欄は空になると案内を自分で描き直すので，することは無い
pub fn changed(_window: HWND) {}

/// 案内の文字を変える
pub fn set_placeholder(window: HWND, placeholder: &str) {
    win32::with_field(window, |field| {
        field.data.borrow_mut().placeholder = placeholder.to_string();
        field.show_prompt();
    });
}

/// 欄にフォーカスを入れて，次に押したキーを受け取る(キー設定の「キーで検索」)．prompt は記録しているあいだの案内．
/// 押したキーは欄に入れず(欄は記録の前の文字に戻す)，WM_FIELD_RECORDED(wparam は 1)で親に知らせる
pub fn start_recording(window: HWND, prompt: &str) {
    win32::with_field(window, |field| {
        let before = field.text();
        {
            let mut data = field.data.borrow_mut();
            // 記録しているあいだにもう一度始めたら，初めの文字を残す
            if data.recording.is_none() {
                data.saved = Some(before);
            }
            data.recording = Some(prompt.to_string());
            data.capture = true;
            data.captured = None;
        }
        // 入力メソッドが「かな」「変換」などのキーを先に取ると欄に届かないので，記録しているあいだは欄より先に受け取る
        field.entry.set_capture(true);
        field.show_prompt();
        field.set_text("");
        field.entry.focus();
        notify_parent(field.parent, window, WM_FIELD_RECORDING, 1);
    });
}

/// キーを押さずに記録をやめ，欄を記録の前の文字に戻す(キーの欄の「記録を停止」)．記録していなければ何もしない
pub fn stop_recording(window: HWND) {
    win32::with_field(window, |field| {
        let stopped = {
            let mut data = field.data.borrow_mut();
            data.recording.take().map(|_| {
                data.capture = false;
                data.saved.take()
            })
        };
        if let Some(saved) = stopped {
            restore(field, window, saved);
        }
    });
}

/// start_recording の記録で押したキーの書き方を受け取る(一度だけ)
pub fn take_captured(window: HWND) -> Option<String> {
    win32::with_field(window, |field| field.data.borrow_mut().captured.take()).flatten()
}

/// 記録をやめたあとの欄を元に戻す．キーを欄に渡すようにし，記録の前の文字を入れ直して，親に知らせる
fn restore(field: &Field, window: HWND, saved: Option<String>) {
    field.entry.set_capture(false);
    field.show_prompt();
    if let Some(saved) = saved {
        field.set_text(&saved);
    }
    notify_parent(field.parent, window, WM_FIELD_RECORDING, 0);
}

/// 押したらキーを記録し始める欄にする(prompt は記録しているあいだの案内)．None なら普通の欄に戻す
/// (欄は前のページの欄を使い回すので，取り出すたびに決め直す)
pub fn set_record_on_click(window: HWND, prompt: Option<&str>) {
    win32::with_field(window, |field| {
        {
            let mut data = field.data.borrow_mut();
            data.record_on_click = prompt.map(str::to_string);
            data.recording = None;
            data.saved = None;
            data.capture = false;
            data.captured = None;
        }
        field.entry.set_capture(false);
        field.show_prompt();
    });
}

/// 入力欄の背景の塗り(Win32 は WM_CTLCOLOREDIT で返す)．GTK の欄は背景を描かず，ウィンドウの画像が見える
pub struct Brush;

impl Brush {
    pub fn new(_color: tokens::Rgb) -> Self {
        // 色が変わったので，欄の文字の色も作り直す
        restyle();
        Self
    }

    /// ウィンドウの手続きが WM_CTLCOLOREDIT に答えたことを示す値(0 でなければよい)
    pub fn handle(&self) -> isize {
        1
    }
}

/// キーの位置の番号(スキャンコード)．crate::keys が位置で見分けるキーだけを，Windows が送る値にする
fn scan_code(key: &Key) -> u16 {
    let position = key.keycode.saturating_sub(KEYCODE_OFFSET);
    LANGUAGE_KEYS
        .iter()
        .find(|(code, _)| *code == position)
        .map_or(0, |(_, scan)| *scan)
}

/// 欄に起きたことを受ける
fn handle(parent: HWND, window: HWND, id: u16, event: &FieldEvent) {
    match *event {
        FieldEvent::Changed => {
            // Win32 の欄と同じく，その場で親に知らせる
            let wparam = ((EN_CHANGE as usize) << 16) | usize::from(id);
            win32::send(parent, WM_COMMAND, wparam, window.0 as isize);
        }
        FieldEvent::Focus(focused) => {
            if !focused {
                // フォーカスが外れたら記録をやめ，欄を記録の前の文字に戻す
                win32::with_field(window, |field| {
                    let stopped = {
                        let mut data = field.data.borrow_mut();
                        data.recording.take().map(|_| {
                            data.capture = false;
                            data.saved.take()
                        })
                    };
                    if let Some(saved) = stopped {
                        restore(field, window, saved);
                    }
                });
            }
            notify_parent(parent, window, WM_FIELD_FOCUS, usize::from(focused));
        }
        FieldEvent::Activate => notify_parent(parent, window, WM_FIELD_ENTER, 0),
        FieldEvent::Tab { shift } => {
            notify_parent(parent, window, WM_FIELD_TAB, usize::from(shift))
        }
        FieldEvent::Escape => notify_parent(parent, window, WM_FIELD_ESCAPE, 0),
        FieldEvent::Pressed => {
            // キーの欄は押したら記録し始める(打って書くこともできる)．次に押したキーをキー設定の書き方
            // (crate::keys::from_key)にして入れ，押すまでは案内を出す．修飾キーだけを押しているあいだは待つ．
            // フォーカスが外れたらやめる
            win32::with_field(window, |field| {
                let started = {
                    let mut data = field.data.borrow_mut();
                    if data.recording.is_none() && data.record_on_click.is_some() {
                        data.recording = data.record_on_click.clone();
                        data.capture = false;
                        data.saved = Some(field.text());
                        true
                    } else {
                        false
                    }
                };
                if started {
                    field.entry.set_capture(true);
                    field.show_prompt();
                    field.set_text("");
                    notify_parent(parent, window, WM_FIELD_RECORDING, 1);
                }
            });
        }
        FieldEvent::Key(key) => {
            let Some(notation) = crate::keys::from_key(
                win32::virtual_key(&key),
                scan_code(&key),
                key.character,
                key.control,
                key.alt,
                key.shift,
            ) else {
                return;
            };
            win32::with_field(window, |field| {
                let (capture, saved) = {
                    let mut data = field.data.borrow_mut();
                    data.recording = None;
                    (std::mem::take(&mut data.capture), data.saved.take())
                };
                field.entry.set_capture(false);
                field.show_prompt();
                if capture {
                    // 押したキーは親に渡し，欄は記録の前の文字に戻す
                    field.data.borrow_mut().captured = Some(notation);
                    field.set_text(&saved.unwrap_or_default());
                    notify_parent(parent, window, WM_FIELD_RECORDED, 1);
                } else {
                    field.set_text(&crate::keys::display(&notation));
                    notify_parent(parent, window, WM_FIELD_RECORDED, 0);
                }
                notify_parent(parent, window, WM_FIELD_RECORDING, 0);
            });
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn 文字の位置と_utf16_の位置を行き来する() {
        // 「🍺」は UTF-16 で 2 つ
        let text = "a🍺b";
        assert_eq!(to_utf16(text, 0), 0);
        assert_eq!(to_utf16(text, 2), 3);
        assert_eq!(to_utf16(text, 9), 4);
        assert_eq!(from_utf16(text, 0), 0);
        assert_eq!(from_utf16(text, 3), 2);
        assert_eq!(from_utf16(text, 4), 3);
        assert_eq!(from_utf16(text, 9), 3);
    }

    #[test]
    fn 書体の並びを_css_の書き方にする() {
        let families = css_families();
        assert!(families.contains("\"Noto Sans CJK JP\""));
        assert!(families.ends_with("sans-serif"));
    }
}
