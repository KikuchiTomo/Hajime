//! GTK の標準のウィンドウ(知らせ・ファイル・フォルダ・色)と，項目を選ぶメニュー(Windows の MessageBox・IFileDialog・ChooseColor・
//! TrackPopupMenu に当たる)．どれも選び終えるまで戻らない(そのあいだも GTK のイベントループは回る)．
//! どの関数も，gtk::init を呼んだスレッド(UI のスレッド)から呼ぶ
#![allow(unsafe_code)]

use crate::sys;
use crate::toplevel::Window;
use std::cell::Cell;
use std::ffi::{c_int, CStr, CString};

/// 知らせのウィンドウの種類
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Message {
    /// 知らせる(OK だけ)
    Information,
    /// 注意を促す(OK だけ)
    Warning,
    /// はい・いいえで尋ねる
    YesNo,
    /// OK・キャンセルで確かめる
    OkCancel,
}

/// ウィンドウの題．空なら NULL にして，GTK の既定の題(「開く」「色を選択」など．デスクトップの言語で出る)に任せる
fn title_pointer(title: &CStr) -> *const std::ffi::c_char {
    if title.is_empty() {
        std::ptr::null()
    } else {
        title.as_ptr()
    }
}

fn parent_widget(parent: Option<&Window>) -> *mut sys::GtkWidget {
    parent.map_or(std::ptr::null_mut(), Window::widget)
}

/// 知らせのウィンドウを出す．「はい」か「OK」で閉じたら true
pub fn message(parent: Option<&Window>, title: &str, text: &str, kind: Message) -> bool {
    let (Ok(title), Ok(text)) = (CString::new(title), CString::new(text)) else {
        return false;
    };
    let (message_type, buttons) = match kind {
        Message::Information => (sys::GTK_MESSAGE_INFO, sys::GTK_BUTTONS_OK),
        Message::Warning => (sys::GTK_MESSAGE_WARNING, sys::GTK_BUTTONS_OK),
        Message::YesNo => (sys::GTK_MESSAGE_QUESTION, sys::GTK_BUTTONS_YES_NO),
        Message::OkCancel => (sys::GTK_MESSAGE_QUESTION, sys::GTK_BUTTONS_OK_CANCEL),
    };
    // SAFETY: init のあとに UI のスレッドで呼ぶ．書式は "%s" で，続く引数は NUL で終わる文字列 1 つ．
    // 作ったウィンドウは閉じたあと destroy する
    let response = unsafe {
        let dialog = sys::gtk_message_dialog_new(
            parent_widget(parent),
            sys::GTK_DIALOG_MODAL,
            message_type,
            buttons,
            c"%s".as_ptr(),
            text.as_ptr(),
        );
        if dialog.is_null() {
            return false;
        }
        sys::gtk_window_set_title(dialog, title.as_ptr());
        let response = sys::gtk_dialog_run(dialog);
        sys::gtk_widget_destroy(dialog);
        response
    };
    response == sys::GTK_RESPONSE_YES || response == sys::GTK_RESPONSE_OK
}

/// ファイルを選ぶウィンドウの出し方
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Choose {
    /// 開くファイルを 1 つ
    Open,
    /// 開くファイルをいくつも
    OpenMany,
    /// 保存するファイル
    Save,
    Folder,
}

/// ファイルを選ぶウィンドウに出す種類(名前と，「*.json」のようなパターン)
pub struct Filter<'a> {
    pub name: &'a str,
    pub patterns: &'a [&'a str],
}

/// ファイルかフォルダを選ぶウィンドウを出し，選んだ場所を返す．キャンセルしたら空．
/// name は保存するときの初めの名前，folder は初めに開くフォルダ
pub fn choose_files(
    parent: Option<&Window>,
    title: &str,
    choose: Choose,
    name: &str,
    folder: Option<&str>,
    filter: Option<&Filter>,
) -> Vec<String> {
    let Ok(title) = CString::new(title) else {
        return Vec::new();
    };
    let action = match choose {
        Choose::Open | Choose::OpenMany => sys::GTK_FILE_CHOOSER_ACTION_OPEN,
        Choose::Save => sys::GTK_FILE_CHOOSER_ACTION_SAVE,
        Choose::Folder => sys::GTK_FILE_CHOOSER_ACTION_SELECT_FOLDER,
    };
    // SAFETY: init のあとに UI のスレッドで呼ぶ．文字列は呼び出しのあいだ有効(GTK が写して持つ)．
    // 作ったウィンドウは閉じたあと unref する．返った場所の一覧と文字列は，写してから放す
    unsafe {
        let dialog = sys::gtk_file_chooser_native_new(
            title_pointer(&title),
            parent_widget(parent),
            action,
            std::ptr::null(),
            std::ptr::null(),
        );
        if dialog.is_null() {
            return Vec::new();
        }
        sys::gtk_file_chooser_set_select_multiple(
            dialog,
            sys::gboolean::from(choose == Choose::OpenMany),
        );
        if choose == Choose::Save {
            sys::gtk_file_chooser_set_do_overwrite_confirmation(dialog, 1);
            if let Ok(name) = CString::new(name) {
                if !name.as_bytes().is_empty() {
                    sys::gtk_file_chooser_set_current_name(dialog, name.as_ptr());
                }
            }
        }
        if let Some(folder) = folder.and_then(|folder| CString::new(folder).ok()) {
            sys::gtk_file_chooser_set_current_folder(dialog, folder.as_ptr());
        }
        if let Some(filter) = filter {
            // 種類はウィンドウが参照を持つ(作ったばかりの種類は，渡すとウィンドウのものになる)
            let entry = sys::gtk_file_filter_new();
            if let Ok(name) = CString::new(filter.name) {
                sys::gtk_file_filter_set_name(entry, name.as_ptr());
            }
            for pattern in filter.patterns {
                if let Ok(pattern) = CString::new(*pattern) {
                    sys::gtk_file_filter_add_pattern(entry, pattern.as_ptr());
                }
            }
            sys::gtk_file_chooser_add_filter(dialog, entry);
        }
        let mut chosen = Vec::new();
        if sys::gtk_native_dialog_run(dialog) == sys::GTK_RESPONSE_ACCEPT {
            let list = sys::gtk_file_chooser_get_filenames(dialog);
            let mut node = list;
            while !node.is_null() {
                let name = (*node).data as *mut std::ffi::c_char;
                if !name.is_null() {
                    chosen.push(CStr::from_ptr(name).to_string_lossy().into_owned());
                    sys::g_free(name.cast());
                }
                node = (*node).next;
            }
            sys::g_slist_free(list);
        }
        sys::g_object_unref(dialog);
        chosen
    }
}

/// 色を選ぶウィンドウを出し，選んだ色(赤・緑・青)を返す．キャンセルしたら None
pub fn choose_color(
    parent: Option<&Window>,
    title: &str,
    current: Option<(u8, u8, u8)>,
) -> Option<(u8, u8, u8)> {
    let title = CString::new(title).ok()?;
    // SAFETY: init のあとに UI のスレッドで呼ぶ．色はこの関数の変数．作ったウィンドウは閉じたあと destroy する
    unsafe {
        let dialog =
            sys::gtk_color_chooser_dialog_new(title_pointer(&title), parent_widget(parent));
        if dialog.is_null() {
            return None;
        }
        sys::gtk_color_chooser_set_use_alpha(dialog, 0);
        if let Some((red, green, blue)) = current {
            let color = sys::GdkRGBA {
                red: f64::from(red) / 255.0,
                green: f64::from(green) / 255.0,
                blue: f64::from(blue) / 255.0,
                alpha: 1.0,
            };
            sys::gtk_color_chooser_set_rgba(dialog, &color);
        }
        let response = sys::gtk_dialog_run(dialog);
        let mut color = sys::GdkRGBA::default();
        sys::gtk_color_chooser_get_rgba(dialog, &mut color);
        sys::gtk_widget_destroy(dialog);
        let channel = |value: f64| (value.clamp(0.0, 1.0) * 255.0).round() as u8;
        (response == sys::GTK_RESPONSE_OK).then(|| {
            (
                channel(color.red),
                channel(color.green),
                channel(color.blue),
            )
        })
    }
}

/// メニューの項目が持つ，選んだ番号の書き込み先と自分の番号
struct MenuChoice {
    chosen: *const Cell<Option<usize>>,
    index: usize,
}

/// 項目を選ぶメニューを出し，選んだ項目の番号を返す．選ばずに閉じたら None．
/// anchor(parent の中のデバイスのピクセル)があればそこを左上に，無ければポインターの位置に出す
pub fn choose_menu(parent: &Window, items: &[&str], anchor: Option<(i32, i32)>) -> Option<usize> {
    unsafe extern "C" fn activated(_item: *mut sys::GtkWidget, data: sys::gpointer) {
        // SAFETY: data は choose_menu が渡した MenuChoice．メニューを閉じるまで有効
        unsafe {
            let choice = &*(data as *const MenuChoice);
            (*choice.chosen).set(Some(choice.index));
        }
    }
    unsafe extern "C" fn quit(_data: sys::gpointer) -> sys::gboolean {
        // SAFETY: choose_menu が回している輪を終える
        unsafe { sys::gtk_main_quit() };
        0
    }
    unsafe extern "C" fn closed(_menu: *mut sys::GtkWidget, _data: sys::gpointer) {
        // 項目を選んだ合図は，メニューを閉じた合図のあとに同じ処理の中で届く．それを受けてから輪を終える
        // SAFETY: 関数は静的で，data は使わない
        unsafe {
            sys::g_idle_add_full(
                sys::G_PRIORITY_DEFAULT_IDLE,
                quit,
                std::ptr::null_mut(),
                None,
            );
        }
    }
    type Plain = unsafe extern "C" fn(*mut sys::GtkWidget, sys::gpointer);
    let chosen = Cell::new(None);
    let choices: Vec<MenuChoice> = (0..items.len())
        .map(|index| MenuChoice {
            chosen: &raw const chosen,
            index,
        })
        .collect();
    // SAFETY: init のあとに UI のスレッドで呼ぶ．メニューはこの関数の中で作って消す．
    // 合図に渡す choices と chosen は，メニューを消すまでこの関数の中で生きている．合図の関数の形は合図の引数に合わせてある
    unsafe {
        let menu = sys::gtk_menu_new();
        if menu.is_null() {
            return None;
        }
        sys::g_object_ref_sink(menu.cast());
        for (item, choice) in items.iter().zip(&choices) {
            let Ok(label) = CString::new(*item) else {
                continue;
            };
            let entry = sys::gtk_menu_item_new_with_label(label.as_ptr());
            sys::g_signal_connect_data(
                entry.cast(),
                c"activate".as_ptr(),
                std::mem::transmute::<Plain, sys::GCallback>(activated),
                (choice as *const MenuChoice).cast_mut().cast(),
                None,
                0,
            );
            sys::gtk_menu_shell_append(menu, entry);
        }
        sys::g_signal_connect_data(
            menu.cast(),
            c"deactivate".as_ptr(),
            std::mem::transmute::<Plain, sys::GCallback>(closed),
            std::ptr::null_mut(),
            None,
            0,
        );
        sys::gtk_menu_attach_to_widget(menu, parent.widget(), std::ptr::null_mut());
        sys::gtk_widget_show_all(menu);
        let window = sys::gtk_widget_get_window(parent.widget());
        match anchor {
            Some((x, y)) if !window.is_null() => {
                let factor: c_int = parent.scale_factor();
                let rect = sys::GdkRectangle {
                    x: x / factor,
                    y: y / factor,
                    width: 1,
                    height: 1,
                };
                sys::gtk_menu_popup_at_rect(
                    menu,
                    window,
                    &rect,
                    sys::GDK_GRAVITY_NORTH_WEST,
                    sys::GDK_GRAVITY_NORTH_WEST,
                    std::ptr::null(),
                );
            }
            _ => sys::gtk_menu_popup_at_pointer(menu, std::ptr::null()),
        }
        // メニューを出せなかった(ポインターをつかめなかった)ときは，閉じた合図が来ないので輪を回さない
        if sys::gtk_widget_get_visible(menu) != 0 {
            sys::gtk_main();
        }
        sys::gtk_widget_destroy(menu);
        sys::g_object_unref(menu.cast());
    }
    chosen.get()
}
