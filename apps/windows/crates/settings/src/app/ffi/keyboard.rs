//! キーボードの種類(初期設定で，入力モードの切り替えキーの選択肢を決める)

use crate::switch_keys::Keyboard;
use windows::Win32::UI::Input::KeyboardAndMouse::{GetKeyboardLayout, GetKeyboardType};

/// GetKeyboardType(0) が返す，日本語のキーボードの種類
const JAPANESE_KEYBOARD: i32 = 7;
/// 右の Alt を文字の入力に使わない，日本語と英語(米国)の言語の番号
const PLAIN_LANGUAGES: [usize; 2] = [0x0411, 0x0409];

pub fn keyboard() -> Keyboard {
    // SAFETY: 引数は種類を尋ねる 0 だけ
    match unsafe { GetKeyboardType(0) } {
        // 0 は調べられなかった
        0 | JAPANESE_KEYBOARD => Keyboard::Japanese,
        _ => {
            // SAFETY: 0 はこのスレッドの配列
            let layout = unsafe { GetKeyboardLayout(0) }.0 as usize;
            let (language, device) = (layout & 0xFFFF, layout >> 16 & 0xFFFF);
            // 上位は配列の番号で，国際配列などの変種では言語の番号と違う
            let plain = PLAIN_LANGUAGES.contains(&language) && PLAIN_LANGUAGES.contains(&device);
            Keyboard::WithoutJapaneseKeys { alt_gr: !plain }
        }
    }
}
