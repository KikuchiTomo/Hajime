//! 配列の行が出したキー(EditOperation::SendKey)を，Fcitx 5 と IBus がアプリに送る形(X のキーシンボル)にする

use ipc::{Key, Modifiers};

/// X の修飾キーの印
const SHIFT: u32 = 1;
const CONTROL: u32 = 1 << 2;
/// Unicode の文字を表すキーシンボルの始まり
const UNICODE: u32 = 0x0100_0000;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SentKey {
    /// X のキーシンボル
    pub symbol: u32,
    /// X の修飾キーの印
    pub modifiers: u32,
    /// evdev のキーコード(linux/input-event-codes.h)．決まらない文字は 0
    pub code: u32,
}

impl SentKey {
    /// 送れるのは，文字・Enter・消すキー・Esc・矢印など．ほかのキーは None
    pub fn new(key: &Key, modifiers: &Modifiers) -> Option<Self> {
        let (symbol, code) = match key {
            Key::Enter => (0xff0d, 28),
            Key::Backspace => (0xff08, 14),
            Key::Delete => (0xffff, 111),
            Key::Escape => (0xff1b, 1),
            Key::Left => (0xff51, 105),
            Key::Up => (0xff52, 103),
            Key::Right => (0xff53, 106),
            Key::Down => (0xff54, 108),
            Key::PageUp => (0xff55, 104),
            Key::PageDown => (0xff56, 109),
            Key::End => (0xff57, 107),
            Key::Home => (0xff50, 102),
            Key::Character { text } => {
                let character = text.chars().next()?;
                let value = u32::from(character);
                let symbol = if character.is_ascii() {
                    value
                } else {
                    UNICODE | value
                };
                (symbol, letter_code(character))
            }
            _ => return None,
        };
        let marks = [(modifiers.shift, SHIFT), (modifiers.control, CONTROL)];
        Some(Self {
            symbol,
            modifiers: marks
                .iter()
                .filter(|(pressed, _)| *pressed)
                .map(|(_, mark)| mark)
                .sum(),
            code,
        })
    }
}

/// 英小文字のキーの evdev のキーコード(QWERTY の位置)．ほかの文字は 0
fn letter_code(character: char) -> u32 {
    [(16, "qwertyuiop"), (30, "asdfghjkl"), (44, "zxcvbnm")]
        .iter()
        .find_map(|(first, row)| {
            row.find(character)
                .map(|index| first + u32::try_from(index).unwrap_or(0))
        })
        .unwrap_or(0)
}

#[cfg(test)]
mod tests {
    use super::*;

    const NONE: Modifiers = Modifiers {
        shift: false,
        control: false,
        alt: false,
    };

    #[test]
    fn キーを_x_のキーシンボルにする() {
        let key = SentKey::new(
            &Key::Left,
            &Modifiers {
                shift: true,
                ..NONE
            },
        )
        .unwrap();
        assert_eq!((key.symbol, key.modifiers, key.code), (0xff51, 1, 105));
        let copy = Key::Character { text: "c".into() };
        let key = SentKey::new(
            &copy,
            &Modifiers {
                control: true,
                ..NONE
            },
        )
        .unwrap();
        assert_eq!((key.symbol, key.modifiers, key.code), (0x63, 4, 46));
        let space = Key::Character {
            text: "\u{3000}".into(),
        };
        assert_eq!(SentKey::new(&space, &NONE).unwrap().symbol, 0x0100_3000);
        assert_eq!(SentKey::new(&Key::Kana, &NONE), None);
    }
}
