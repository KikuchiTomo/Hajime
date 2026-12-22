//! 修飾キーを，ほかのキーと組み合わせずに押して離したか(「左の Alt を 1 回押す」)を見分ける(R-09)．
//! Fcitx 5 と IBus のブリッジも同じものを使う．macOS は core の SoloKeyTap が同じ判定をする
#![forbid(unsafe_code)]

use crate::key::{VK_LMENU, VK_MENU, VK_RMENU};
use ipc::{Key, KeyInput, Modifiers};

/// 単独で押したとみなす，押してから離すまでの時間の上限(ミリ秒．core の DefaultSettings.soloKeyMilliseconds と同じ値)
const MAXIMUM_MILLISECONDS: u32 = 400;

#[derive(Debug, Default)]
pub struct SoloTap {
    held: Option<Held>,
}

#[derive(Debug)]
struct Held {
    key: Key,
    pressed_at: u32,
    /// ほかのキーを押していないか
    alone: bool,
}

/// フックに届いたキーの扱い
#[derive(Debug, PartialEq, Eq, Clone, Copy)]
pub enum Filtered {
    /// アプリに渡す
    Pass,
    /// 取り除く
    Take,
    /// 取り除き，単独で押したキーとしてエンジンに送る
    Tapped,
}

impl SoloTap {
    /// 割り当てた修飾キーを押した．押し続けて OS がくり返したときは，はじめに押した時刻のままにする
    pub fn press(&mut self, key: Key, at: u32) {
        match &mut self.held {
            Some(held) if held.key == key => {}
            Some(held) => held.alone = false,
            None => {
                self.held = Some(Held {
                    key,
                    pressed_at: at,
                    alone: true,
                });
            }
        }
    }

    /// ほかのキーを押した
    pub fn interrupt(&mut self) {
        if let Some(held) = &mut self.held {
            held.alone = false;
        }
    }

    /// 入力先が替わった．離したことが届かないことがあるので，押しているものを忘れる
    pub fn reset(&mut self) {
        self.held = None;
    }

    /// このキーを押したことを受け取っているか(離したことも受け取る)
    pub fn holds(&self, key: &Key) -> bool {
        self.held.as_ref().is_some_and(|held| held.key == *key)
    }

    /// フックに届いたキーを見て，アプリに渡すかを決める．key は Alt なら左右どちらか，takes は，いま押した Alt を割り当てのキーとして
    /// 受け取るか(割り当てていて，Shift や Ctrl を先に押していない)．押したことを取り除いた Alt は，離したことも取り除く
    /// (片方だけをアプリに見せない)．左右を一緒に押したら，あとの Alt はアプリに渡す
    pub fn filter(&mut self, key: Option<Key>, released: bool, takes: bool, at: u32) -> Filtered {
        let Some(key) = key else {
            if !released {
                self.interrupt();
            }
            return Filtered::Pass;
        };
        match (self.holds(&key), released) {
            (true, true) if self.release(&key, at) => Filtered::Tapped,
            (true, _) => Filtered::Take,
            (false, true) => Filtered::Pass,
            (false, false) if takes && self.held.is_none() => {
                self.press(key, at);
                Filtered::Take
            }
            (false, false) => {
                self.interrupt();
                Filtered::Pass
            }
        }
    }

    /// 修飾キーを離した．単独で押して離したなら true
    pub fn release(&mut self, key: &Key, at: u32) -> bool {
        if !self.holds(key) {
            return false;
        }
        self.held.take().is_some_and(|held| {
            held.alone && at.wrapping_sub(held.pressed_at) <= MAXIMUM_MILLISECONDS
        })
    }
}

/// 仮想キーが左右どちらの Alt か．左右を区別しない仮想キーでは，右の Alt は拡張キーになる
pub fn alt_key(vk: u16, extended: bool) -> Option<Key> {
    match vk {
        VK_LMENU => Some(Key::LeftAlt),
        VK_RMENU => Some(Key::RightAlt),
        VK_MENU if extended => Some(Key::RightAlt),
        VK_MENU => Some(Key::LeftAlt),
        _ => None,
    }
}

/// エンジンに送る，単独で押した修飾キーの打鍵
pub fn input(key: Key, at: Option<u32>) -> KeyInput {
    KeyInput {
        key,
        modifiers: Modifiers {
            shift: false,
            control: false,
            alt: false,
        },
        key_label: None,
        is_keypad: false,
        pressed_at: at,
        is_repeat: None,
        sets_mode: None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn 単独で押して離したときだけ働く() {
        let mut tap = SoloTap::default();
        tap.press(Key::LeftAlt, 1000);
        assert!(tap.holds(&Key::LeftAlt));
        assert!(tap.release(&Key::LeftAlt, 1100));
        assert!(!tap.release(&Key::LeftAlt, 1100));
        // ほかのキーと組み合わせた
        tap.press(Key::LeftAlt, 2000);
        tap.interrupt();
        assert!(!tap.release(&Key::LeftAlt, 2050));
        // 左右を一緒に押した
        tap.press(Key::LeftAlt, 3000);
        tap.press(Key::RightAlt, 3010);
        assert!(!tap.release(&Key::RightAlt, 3020));
        assert!(!tap.release(&Key::LeftAlt, 3030));
        // 入力先が替わった
        tap.press(Key::RightAlt, 4000);
        tap.reset();
        assert!(!tap.release(&Key::RightAlt, 4050));
    }

    #[test]
    fn 割り当てた_alt_だけの押し離しを取り除く() {
        use Filtered::{Pass, Take, Tapped};
        let right = || Some(Key::RightAlt);
        let left = || Some(Key::LeftAlt);
        let mut tap = SoloTap::default();
        assert_eq!(tap.filter(right(), false, true, 1000), Take);
        assert_eq!(tap.filter(right(), true, true, 1060), Tapped);
        // 押し続けたとき(くり返しも取り除く)は，切り替えずに取り除く
        assert_eq!(tap.filter(right(), false, true, 2000), Take);
        assert_eq!(tap.filter(right(), false, true, 2500), Take);
        assert_eq!(tap.filter(right(), true, true, 3000), Take);
        // Alt+F: F はアプリに渡し，Alt を離しても切り替えない
        assert_eq!(tap.filter(right(), false, true, 4000), Take);
        assert_eq!(tap.filter(None, false, false, 4050), Pass);
        assert_eq!(tap.filter(None, true, false, 4080), Pass);
        assert_eq!(tap.filter(right(), true, true, 4100), Take);
        // 割り当てていない Alt と，Ctrl と一緒の Alt(AltGr)は，押しも離しも渡す
        assert_eq!(tap.filter(left(), false, false, 5000), Pass);
        assert_eq!(tap.filter(left(), true, false, 5060), Pass);
        // 取り除いたあとで Ctrl を押しても，離すまで取り除く
        assert_eq!(tap.filter(right(), false, true, 6000), Take);
        assert_eq!(tap.filter(None, false, false, 6010), Pass);
        assert_eq!(tap.filter(right(), false, false, 6020), Take);
        assert_eq!(tap.filter(right(), true, false, 6030), Take);
        // 左右を一緒に押した
        assert_eq!(tap.filter(right(), false, true, 7000), Take);
        assert_eq!(tap.filter(left(), false, true, 7010), Pass);
        assert_eq!(tap.filter(left(), true, true, 7020), Pass);
        assert_eq!(tap.filter(right(), true, true, 7030), Take);
        // 離したことがほかのアプリに届いた(Alt+Tab)あとは，入力先が移ったときに忘れる
        assert_eq!(tap.filter(right(), false, true, 8000), Take);
        tap.reset();
        assert_eq!(tap.filter(right(), true, true, 8100), Pass);
    }

    #[test]
    fn 押し続けたときは働かない_くり返しで時刻を延ばさない() {
        let mut tap = SoloTap::default();
        tap.press(Key::RightAlt, 1000);
        tap.press(Key::RightAlt, 1390);
        assert!(!tap.release(&Key::RightAlt, 1401));
        // 時刻が一周しても測れる
        tap.press(Key::RightAlt, u32::MAX - 10);
        assert!(tap.release(&Key::RightAlt, 50));
    }

    #[test]
    fn 左右の_alt_を見分ける() {
        assert_eq!(alt_key(VK_MENU, false), Some(Key::LeftAlt));
        assert_eq!(alt_key(VK_MENU, true), Some(Key::RightAlt));
        assert_eq!(alt_key(VK_RMENU, false), Some(Key::RightAlt));
        assert_eq!(alt_key(0x41, false), None);
    }
}
