use crate::key::{RawKey, VK_CONTROL, VK_MENU, VK_SHIFT};
use ipc::Modifiers;
use windows::Win32::Foundation::{LPARAM, WPARAM};
use windows::Win32::System::SystemInformation::GetTickCount;
use windows::Win32::UI::Input::KeyboardAndMouse::{
    GetAsyncKeyState, GetKeyState, GetKeyboardLayout, GetKeyboardState, SendInput, ToUnicodeEx,
    HKL, INPUT, INPUT_0, INPUT_KEYBOARD, KEYBDINPUT, KEYBD_EVENT_FLAGS, KEYEVENTF_EXTENDEDKEY,
    KEYEVENTF_KEYUP, VIRTUAL_KEY,
};
use windows::Win32::UI::WindowsAndMessaging::{GetMessageExtraInfo, GetMessageTime};

const VK_CAPITAL: usize = 0x14;
const VK_LSHIFT: usize = 0xA0;
const VK_RSHIFT: usize = 0xA1;
const VK_LCONTROL: usize = 0xA2;
const VK_RCONTROL: usize = 0xA3;
const VK_LMENU: usize = 0xA4;
const VK_RMENU: usize = 0xA5;
const TO_UNICODE_KEEP_STATE: u32 = 0x4;
const PRESSED: u8 = 0x80;
/// CapsLock のスキャンコード
const SCAN_CAPS_LOCK: u16 = 0x3A;
const LANGID_JAPANESE: usize = 0x0411;

pub fn read(wparam: WPARAM, lparam: LPARAM) -> Option<RawKey> {
    read_with(wparam, lparam, false)
}

/// ignore_caps_lock: 大文字のロックを無いものとして，打つ文字を決める(CapsLock を切り替えのキーに割り当てているとき)
pub fn read_with(wparam: WPARAM, lparam: LPARAM, ignore_caps_lock: bool) -> Option<RawKey> {
    let vk = u16::try_from(wparam.0).ok()?;
    let scan = ((lparam.0 >> 16) & 0xff) as u32;
    // 拡張キー(E0 の付くキー．テンキーの / や矢印など)
    let extended = (lparam.0 >> 24) & 1 != 0;
    let mut state = [0u8; 256];
    unsafe { GetKeyboardState(&mut state).ok()? };
    if ignore_caps_lock {
        state[VK_CAPITAL] &= !1;
    }
    // 修飾キーは今のキーボードの状態からも読む．Windows 11 のメモ帳など(XAML のアプリ)では，入力のスレッドから見た
    // キーの状態に Shift・Ctrl・Alt が入らず，Shift+← などが ← として届いていた
    for modifier in [
        VK_SHIFT as usize,
        VK_LSHIFT,
        VK_RSHIFT,
        VK_CONTROL as usize,
        VK_LCONTROL,
        VK_RCONTROL,
        VK_MENU as usize,
        VK_LMENU,
        VK_RMENU,
    ] {
        // SAFETY: 引数は仮想キーの番号だけ．上の位(負)が今押されていること
        if unsafe { GetAsyncKeyState(modifier as i32) } < 0 {
            state[modifier] |= PRESSED;
        }
    }
    let pressed = |vk: u16| state[vk as usize] & PRESSED != 0;
    let modifiers = Modifiers {
        shift: pressed(VK_SHIFT),
        control: pressed(VK_CONTROL),
        alt: pressed(VK_MENU),
    };
    let layout = unsafe { GetKeyboardLayout(0) };
    let japanese_layout = (layout.0 as usize & 0xffff) == LANGID_JAPANESE;

    let mut without_control = state;
    for index in [
        VK_CONTROL as usize,
        VK_LCONTROL,
        VK_RCONTROL,
        VK_MENU as usize,
        VK_LMENU,
        VK_RMENU,
    ] {
        without_control[index] = 0;
    }
    let text = character(vk, scan, &without_control, layout);
    let label = crate::key::jis_label(scan as u16, extended);
    Some(RawKey {
        vk,
        text,
        modifiers,
        japanese_layout,
        label,
        scan: scan as u16,
        extended,
        caps_lock: state[VK_CAPITAL] & 1 != 0,
        // TSF は，アプリがキーのメッセージを取り出して渡すあいだにここを呼ぶので，そのメッセージの時刻になる
        pressed_at: message_time(),
        // WM_KEYDOWN の lParam の 30 ビット目は，前から押されていたか
        repeated: (lparam.0 >> 30) & 1 != 0,
    })
}

/// 大文字のロックがかかっているか
pub fn caps_lock_on() -> bool {
    // SAFETY: 引数は仮想キーの番号だけ．下の位が，ロックがかかっていること
    unsafe { GetKeyState(VK_CAPITAL as i32) & 1 != 0 }
}

/// CapsLock のキーを今押しているか
pub fn caps_lock_pressed() -> bool {
    // SAFETY: 引数は仮想キーの番号だけ．上の位(負)が今押されていること
    unsafe { GetAsyncKeyState(VK_CAPITAL as i32) < 0 }
}

/// CapsLock を 1 回押して離したことにして，大文字のロックを反転する．キーを離したあとに呼ぶ(押しているあいだは，くり返しの
/// 打鍵とみなされて反転しない)．OS は CapsLock を TSF に渡す前にロックを反転しているので，ロックを元に戻すのに使う．
/// この打鍵は，このあと TSF にも届く(呼ぶ側が見分ける)
pub fn toggle_caps_lock() {
    let key = |flags: KEYBD_EVENT_FLAGS| INPUT {
        r#type: INPUT_KEYBOARD,
        Anonymous: INPUT_0 {
            ki: KEYBDINPUT {
                wVk: VIRTUAL_KEY(VK_CAPITAL as u16),
                wScan: SCAN_CAPS_LOCK,
                dwFlags: flags,
                time: 0,
                dwExtraInfo: 0,
            },
        },
    };
    let inputs = [key(KEYBD_EVENT_FLAGS(0)), key(KEYEVENTF_KEYUP)];
    // SAFETY: 渡すのは，このスレッドで作った入力の配列と，その 1 つの大きさ
    unsafe { SendInput(&inputs, std::mem::size_of::<INPUT>() as i32) };
}

/// 打鍵をアプリに送り直す(押して離す)．押した時の修飾キーをもう離していたら，一緒に押したことにする．
/// 送れなければ(権限の低いアプリの中など) false．この打鍵は，このあと TSF にも届く(呼ぶ側が見分ける)
pub fn resend(wparam: WPARAM, lparam: LPARAM, modifiers: &Modifiers) -> bool {
    let Ok(vk) = u16::try_from(wparam.0) else {
        return false;
    };
    let scan = ((lparam.0 >> 16) & 0xff) as u16;
    let key = |vk: u16, scan: u16, flags: KEYBD_EVENT_FLAGS| INPUT {
        r#type: INPUT_KEYBOARD,
        Anonymous: INPUT_0 {
            ki: KEYBDINPUT {
                wVk: VIRTUAL_KEY(vk),
                wScan: scan,
                dwFlags: flags,
                time: 0,
                dwExtraInfo: 0,
            },
        },
    };
    let released: Vec<u16> = [
        (modifiers.shift, VK_SHIFT),
        (modifiers.control, VK_CONTROL),
        (modifiers.alt, VK_MENU),
    ]
    .into_iter()
    // SAFETY: 引数は仮想キーの番号だけ．上の位(負)が今押されていること
    .filter(|(wanted, vk)| *wanted && unsafe { GetAsyncKeyState(i32::from(*vk)) } >= 0)
    .map(|(_, vk)| vk)
    .collect();
    let extended = if is_extended(lparam) {
        KEYEVENTF_EXTENDEDKEY
    } else {
        KEYBD_EVENT_FLAGS(0)
    };
    let mut inputs: Vec<INPUT> = released
        .iter()
        .map(|vk| key(*vk, 0, KEYBD_EVENT_FLAGS(0)))
        .collect();
    inputs.push(key(vk, scan, extended));
    inputs.push(key(vk, scan, extended | KEYEVENTF_KEYUP));
    inputs.extend(released.iter().rev().map(|vk| key(*vk, 0, KEYEVENTF_KEYUP)));
    // SAFETY: 渡すのは，この関数で作った入力の配列と，その 1 つの大きさ
    let sent = unsafe { SendInput(&inputs, std::mem::size_of::<INPUT>() as i32) };
    sent as usize == inputs.len()
}

/// 打ち直した打鍵に付ける印(下の 16 ビットは番号)
const REPLAY_MARK: usize = 0x484A_0000;

/// いま扱っている打鍵に付いた，打ち直しの番号(replay)．利用者の打鍵なら None
pub fn replay_mark() -> Option<u16> {
    // SAFETY: 引数は無く，このスレッドが最後に取り出したメッセージに付いた値を返すだけ
    let extra = unsafe { GetMessageExtraInfo() }.0 as usize & 0xffff_ffff;
    (extra & 0xffff_0000 == REPLAY_MARK).then_some((extra & 0xffff) as u16)
}

/// 打鍵(仮想キー，lParam，打ったときの修飾キー，番号)を，打った順にアプリへ打ち直す．
/// 修飾キーは，押していなければ押したことにする．今押している修飾キーは離さない(can_replay を確かめてから呼ぶ)
pub fn replay(strokes: &[(WPARAM, LPARAM, Modifiers, u16)]) -> bool {
    let key = |vk: u16, scan: u16, flags: KEYBD_EVENT_FLAGS, extra: usize| INPUT {
        r#type: INPUT_KEYBOARD,
        Anonymous: INPUT_0 {
            ki: KEYBDINPUT {
                wVk: VIRTUAL_KEY(vk),
                wScan: scan,
                dwFlags: flags,
                time: 0,
                dwExtraInfo: extra,
            },
        },
    };
    let held = physical_modifiers();
    let mut inputs = Vec::new();
    for (wparam, lparam, modifiers, mark) in strokes {
        let Ok(vk) = u16::try_from(wparam.0) else {
            continue;
        };
        let added: Vec<u16> = [
            (modifiers.shift && !held.shift, VK_SHIFT),
            (modifiers.control && !held.control, VK_CONTROL),
            (modifiers.alt && !held.alt, VK_MENU),
        ]
        .into_iter()
        .filter_map(|(adds, vk)| adds.then_some(vk))
        .collect();
        let scan = ((lparam.0 >> 16) & 0xff) as u16;
        let extended = if is_extended(*lparam) {
            KEYEVENTF_EXTENDEDKEY
        } else {
            KEYBD_EVENT_FLAGS(0)
        };
        let extra = REPLAY_MARK | usize::from(*mark);
        inputs.extend(added.iter().map(|vk| key(*vk, 0, KEYBD_EVENT_FLAGS(0), 0)));
        inputs.push(key(vk, scan, extended, extra));
        inputs.push(key(vk, scan, extended | KEYEVENTF_KEYUP, extra));
        inputs.extend(added.iter().rev().map(|vk| key(*vk, 0, KEYEVENTF_KEYUP, 0)));
    }
    // SAFETY: 渡すのは，この関数で作った入力の配列と，その 1 つの大きさ
    let sent = unsafe { SendInput(&inputs, std::mem::size_of::<INPUT>() as i32) };
    sent as usize == inputs.len()
}

/// 今，実際に押している修飾キー
fn physical_modifiers() -> Modifiers {
    // SAFETY: 引数は仮想キーの番号だけ．上の位(負)が今押されていること
    let pressed = |vk: u16| unsafe { GetAsyncKeyState(i32::from(vk)) } < 0;
    Modifiers {
        shift: pressed(VK_SHIFT),
        control: pressed(VK_CONTROL),
        alt: pressed(VK_MENU),
    }
}

/// 今打ち直しても，打ったときと同じキーになるか．打ったときに無かった修飾キーを利用者が押していれば，離すまで待つ
/// (離したことにすると，Alt だけを押したものとしてメニューが動くなど，別の働きになる)
pub fn can_replay<'a>(strokes: impl IntoIterator<Item = &'a Modifiers>) -> bool {
    const LEFT_WINDOWS: i32 = 0x5B;
    const RIGHT_WINDOWS: i32 = 0x5C;
    let held = physical_modifiers();
    // SAFETY: 引数は仮想キーの番号だけ
    let windows = [LEFT_WINDOWS, RIGHT_WINDOWS]
        .iter()
        .any(|vk| unsafe { GetAsyncKeyState(*vk) } < 0);
    !windows
        && strokes.into_iter().all(|wanted| {
            (wanted.shift || !held.shift)
                && (wanted.control || !held.control)
                && (wanted.alt || !held.alt)
        })
}

/// いま押している修飾キー
pub fn pressed_modifiers() -> Modifiers {
    // SAFETY: 引数は仮想キーの番号だけ．上の位(負)が，このスレッドが受け取った打鍵の時点で押されていること
    let pressed = |vk: u16| unsafe { GetKeyState(i32::from(vk)) } < 0;
    Modifiers {
        shift: pressed(VK_SHIFT),
        control: pressed(VK_CONTROL),
        alt: pressed(VK_MENU),
    }
}

/// 溜めた打鍵が入れる文字(打ったときの修飾キーで，OS の配列のまま)．文字のキーでなければ None
pub fn typed(wparam: WPARAM, lparam: LPARAM, modifiers: &Modifiers) -> Option<char> {
    let vk = u32::try_from(wparam.0).ok()?;
    let mut state = [0u8; 256];
    if modifiers.shift {
        state[usize::from(VK_SHIFT)] = 0x80;
    }
    let mut buffer = [0u16; 4];
    let scan = ((lparam.0 >> 16) & 0xff) as u32;
    // SAFETY: state と buffer は呼び出しのあいだ生きている．0 は今のスレッドの配列
    let count = unsafe {
        let layout = GetKeyboardLayout(0);
        ToUnicodeEx(
            vk,
            scan,
            &state,
            &mut buffer,
            TO_UNICODE_KEEP_STATE,
            Some(layout),
        )
    };
    let text = usize::try_from(count)
        .ok()
        .and_then(|count| buffer.get(..count))?;
    char::decode_utf16(text.iter().copied())
        .next()?
        .ok()
        .filter(|letter| !letter.is_control())
}

/// 打ったときに押していなかった修飾キーを，今押しているか(送り直すと，別のショートカットになる)
pub fn presses_other_modifiers(modifiers: &Modifiers) -> bool {
    [
        (modifiers.shift, VK_SHIFT),
        (modifiers.control, VK_CONTROL),
        (modifiers.alt, VK_MENU),
    ]
    .into_iter()
    // SAFETY: 引数は仮想キーの番号だけ．上の位(負)が今押されていること
    .any(|(wanted, vk)| !wanted && unsafe { GetAsyncKeyState(i32::from(vk)) } < 0)
}

/// 拡張キーか(lParam の 24 ビット目)．右の Alt は，左の Alt と同じ仮想キーで拡張キーになる
pub fn is_extended(lparam: LPARAM) -> bool {
    (lparam.0 >> 24) & 1 != 0
}

/// Shift か Ctrl を押しているか
pub fn shift_or_control_pressed() -> bool {
    [VK_SHIFT, VK_CONTROL].iter().any(|vk| {
        // SAFETY: 引数は仮想キーの番号だけ．上の位(負)が今押されていること
        unsafe { GetKeyState(i32::from(*vk)) < 0 }
    })
}

/// OS がキーを受けた時刻(ミリ秒．32 ビットで一周する)
pub fn message_time() -> u32 {
    // SAFETY: 引数は無く，このスレッドが最後に取り出したメッセージの時刻を返すだけ
    unsafe { GetMessageTime() as u32 }
}

/// 今の時刻(ミリ秒．32 ビットで一周する)．message_time と同じ時計．フックの中では，message_time はまだ前のメッセージの時刻
pub fn now() -> u32 {
    // SAFETY: 引数は無く，起動してからの時間を返すだけ
    unsafe { GetTickCount() }
}

fn character(vk: u16, scan: u32, state: &[u8; 256], layout: HKL) -> Option<char> {
    let mut buffer = [0u16; 8];
    let count = unsafe {
        ToUnicodeEx(
            u32::from(vk),
            scan,
            state,
            &mut buffer,
            TO_UNICODE_KEEP_STATE,
            Some(layout),
        )
    };
    let length = usize::try_from(count)
        .ok()
        .filter(|count| (1..=2).contains(count))?;
    let mut decoded = char::decode_utf16(buffer[..length].iter().copied());
    let first = decoded.next()?.ok()?;
    decoded.next().is_none().then_some(first)
}
