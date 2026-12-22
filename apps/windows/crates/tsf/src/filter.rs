#![forbid(unsafe_code)]

use ipc::{InputMode, Key, KeyChord, KeyInput, Modifiers, SessionState};

pub fn consumes(state: Option<&SessionState>, input: &KeyInput) -> bool {
    let Some(state) = state else { return false };
    if state.is_composing {
        return true;
    }
    if input.sets_mode.is_some() {
        return switches_mode(state);
    }
    let chord = normalized(&input.key, &input.modifiers);
    if state
        .consumed_keys
        .iter()
        .any(|bound| normalized(&bound.key, &bound.modifiers) == chord)
    {
        return true;
    }
    let types_text = match &input.key {
        // 英字のまま打つ入力方式では，入力していないときの数字と記号は受け取らない(エンジンはアプリに渡すので，答えをそろえる)
        Key::Character { text } if state.consumes_only_letters == Some(true) => {
            text.chars().all(|c| c.is_ascii_alphabetic())
        }
        Key::Character { .. } => true,
        _ => false,
    };
    state.mode == InputMode::Japanese
        && types_text
        && !input.modifiers.control
        && !input.modifiers.alt
}

/// 入力モードを切り替えられる入力先か．「IME を使わない」のアプリでは，エンジンは本当のモードと別に英数と伝え，
/// モードを変えるキーを受け取らない．そのときだけ，入力していないのに ¥ のキーが表に無い(core の WireTranslation)
pub fn switches_mode(state: &SessionState) -> bool {
    state.is_composing
        || state
            .consumed_keys
            .iter()
            .any(|bound| bound.key == Key::Yen)
}

/// OS の入力モード(OPENCLOSE)が wanted になったとき，エンジンに伝えるか．known は写してあるエンジンのモード．
/// 返事を待っている(waits)あいだは，写したモードが古いので，同じに見えても伝える．伝えないと，続けて閉じて開いたとき
/// (IMM32 のアプリの窓に戻ったときなど)に「閉じた」だけがエンジンに残る
pub fn reports_mode(known: Option<InputMode>, waits: bool, wanted: InputMode) -> bool {
    waits || known != Some(wanted)
}

/// OS の入力モード(OPENCLOSE)に書く値．open_close は今の値(まだ書かれていなければ None)．そろっていれば書かないので None．
/// エンジンは，新しいセッションのモードがはじめから合っていれば，切り替えの指示を返さない．そのままだと新しい窓の値が空か「閉じた」の
/// ままになり，IME の状態を読む道具が英数とみなし，窓の値を引き継ぐ次の窓も英数で始まる恐れがある．
/// 「IME を使わない」のアプリには本当のモードを伝えられていないので，書かない
pub fn open_close_to_write(
    state: Option<&SessionState>,
    open_close: Option<InputMode>,
) -> Option<InputMode> {
    let state = state.filter(|state| switches_mode(state))?;
    (open_close != Some(state.mode)).then_some(state.mode)
}

/// アプリに渡したあとで英数のモードに戻すキーか(エンジンがゲームと見分けた入力先の Enter と Esc)．受け取るキーには使わない
pub fn returns_to_direct(state: Option<&SessionState>, input: &KeyInput) -> bool {
    let Some(keys) = state.and_then(|state| state.direct_after_keys.as_ref()) else {
        return false;
    };
    let chord = normalized(&input.key, &input.modifiers);
    !consumes(state, input)
        && keys
            .iter()
            .any(|key| normalized(&key.key, &key.modifiers) == chord)
}

/// 単独で押したら知らせるよう，エンジンが頼んだ修飾キーか(切り替えなどのキーに割り当てた左右の Alt)
pub fn wants_solo(state: Option<&SessionState>, key: &Key) -> bool {
    state
        .and_then(|state| state.solo_keys.as_ref())
        .is_some_and(|keys| keys.contains(key))
}

/// CapsLock を，切り替えなどのキーとして受け取るか．エンジンが頼んだときの，Shift などを押していない CapsLock だけ
/// (Shift を押したものは，これまでどおり OS が大文字のロックをかける)
pub fn takes_caps_lock(state: Option<&SessionState>, input: &KeyInput) -> bool {
    input.key == Key::CapsLock
        && !input.modifiers.shift
        && !input.modifiers.control
        && !input.modifiers.alt
        && wants_solo(state, &Key::CapsLock)
}

/// キーを離したことも，エンジンに知らせるか
pub fn wants_release(state: Option<&SessionState>) -> bool {
    state.is_some_and(|state| state.wants_key_releases == Some(true))
}

/// TSF に「予約したキー」(PreserveKey)として登録するキー．Alt の付いたキー(Ctrl+Alt+E など)は，Windows 11 のメモ帳などの
/// XAML の入力欄では AltGr の文字入力として扱われ，キーのシンク(OnTestKeyDown・OnKeyDown)を通らないので，予約して受け取る．
/// 組み立て中はエンジンが表のキーを返さない(すべてのキーを受け取る)ので None を返し，前の登録をそのまま使う
pub fn preserved_chords(state: &SessionState) -> Option<Vec<KeyChord>> {
    if state.is_composing {
        return None;
    }
    let mut chords: Vec<KeyChord> = Vec::new();
    for bound in &state.consumed_keys {
        if !bound.modifiers.alt {
            continue;
        }
        let chord = normalized(&bound.key, &bound.modifiers);
        if !chords.contains(&chord) {
            chords.push(chord);
        }
    }
    Some(chords)
}

/// 組み立て中(入力中・変換中)に足して予約するキー．Alt+英字・数字・記号・矢印．
/// Windows 11 のメモ帳などの XAML の入力欄では，Alt の付いたキーがアプリのメニュー(Alt+F の「ファイル」など)に回り，
/// キーのシンクを通らないので，変換中の Alt+→(要確認の文節)や文節へ移るキー(Alt+A など)が届かない．
/// 組み立て中はもともとすべてのキーを受け取る(consumes)ので，予約しても振る舞いは変わらない．
/// 組み立てが終われば外し，アプリのメニューはこれまでどおり開く
pub fn composing_chords() -> Vec<KeyChord> {
    let alt = Modifiers {
        shift: false,
        control: false,
        alt: true,
    };
    let characters = ('a'..='z')
        .chain('0'..='9')
        .chain([';', ',', '.', '/', '-'])
        .map(|character| Key::Character {
            text: character.to_string(),
        });
    characters
        .chain([Key::Left, Key::Right, Key::Up, Key::Down])
        .map(|key| KeyChord {
            key,
            modifiers: alt.clone(),
        })
        .collect()
}

/// 予約するキー．組み立て中は，入力していないときの表のキー(idle)に composing_chords を足す
pub fn chords_while(composing: bool, idle: &[KeyChord]) -> Vec<KeyChord> {
    let mut chords = idle.to_vec();
    if composing {
        for chord in composing_chords() {
            if !chords.contains(&chord) {
                chords.push(chord);
            }
        }
    }
    chords
}

fn normalized(key: &Key, modifiers: &Modifiers) -> KeyChord {
    let (key, shift) = match key {
        Key::Character { text } => {
            let is_letter = text.chars().next().is_some_and(char::is_alphabetic);
            (
                Key::Character {
                    text: text.to_lowercase(),
                },
                modifiers.shift && is_letter,
            )
        }
        other => (other.clone(), modifiers.shift),
    };
    KeyChord {
        key,
        modifiers: Modifiers {
            shift,
            control: modifiers.control,
            alt: modifiers.alt,
        },
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn plain() -> Modifiers {
        Modifiers {
            shift: false,
            control: false,
            alt: false,
        }
    }

    fn input(key: Key, modifiers: Modifiers) -> KeyInput {
        KeyInput {
            key,
            modifiers,
            key_label: None,
            is_keypad: false,
            pressed_at: None,
            is_repeat: None,
            sets_mode: None,
        }
    }

    fn state(mode: InputMode, is_composing: bool, consumed_keys: Vec<KeyChord>) -> SessionState {
        SessionState {
            mode,
            is_composing,
            consumed_keys,
            wake_after_milliseconds: None,
            preceding_text_length: None,
            keyboard_layout: None,
            direct_after_keys: None,
            wants_key_releases: None,
            solo_keys: None,
            candidates: None,
            passes_unlisted_keys: None,
            consumes_only_letters: None,
        }
    }

    #[test]
    fn ime_on_と_ime_off_は_ime_を使わないアプリのほかで受け取る() {
        let yen = KeyChord {
            key: Key::Yen,
            modifiers: plain(),
        };
        let mut on = input(Key::Kana, plain());
        on.sets_mode = Some(InputMode::Japanese);
        // 「かな」のキーが表に無くても受け取る．もう日本語でも受け取る(アプリに渡さない)
        for mode in [InputMode::Direct, InputMode::Japanese] {
            assert!(consumes(Some(&state(mode, false, vec![yen.clone()])), &on));
        }
        assert!(consumes(
            Some(&state(InputMode::Japanese, true, vec![])),
            &on
        ));
        assert!(!consumes(
            Some(&state(InputMode::Direct, false, vec![])),
            &on
        ));
        assert!(!consumes(None, &on));
    }

    #[test]
    fn os_の入力モードは返事を待っているあいだは同じに見えても伝える() {
        use InputMode::{Direct, Japanese};
        assert!(!reports_mode(Some(Japanese), false, Japanese));
        assert!(reports_mode(Some(Japanese), false, Direct));
        assert!(reports_mode(None, false, Japanese));
        // 「閉じた」の返事がまだ届かず，写したモードは日本語のまま．続けて「開いた」も伝える
        assert!(reports_mode(Some(Japanese), true, Japanese));
    }

    #[test]
    fn 新しい窓の_os_の入力モードをエンジンのモードにそろえる() {
        use InputMode::{Direct, Japanese};
        let yen = KeyChord {
            key: Key::Yen,
            modifiers: plain(),
        };
        let japanese = state(Japanese, false, vec![yen.clone()]);
        assert_eq!(open_close_to_write(Some(&japanese), None), Some(Japanese));
        assert_eq!(
            open_close_to_write(Some(&japanese), Some(Direct)),
            Some(Japanese)
        );
        assert_eq!(open_close_to_write(Some(&japanese), Some(Japanese)), None);
        let direct = state(Direct, false, vec![yen]);
        assert_eq!(open_close_to_write(Some(&direct), None), Some(Direct));
        // 「IME を使わない」のアプリ
        let excluded = state(Direct, false, vec![]);
        assert_eq!(open_close_to_write(Some(&excluded), Some(Japanese)), None);
        assert_eq!(open_close_to_write(None, Some(Japanese)), None);
    }

    #[test]
    fn capslock_は頼まれたときの修飾キーなしだけ受け取る() {
        let mut asked = state(InputMode::Direct, false, vec![]);
        asked.solo_keys = Some(vec![Key::CapsLock]);
        let caps = |modifiers| input(Key::CapsLock, modifiers);
        assert!(takes_caps_lock(Some(&asked), &caps(plain())));
        // 組み立て中でも，割り当てていなければ OS に任せる
        let mut composing = state(InputMode::Japanese, true, vec![]);
        assert!(!takes_caps_lock(Some(&composing), &caps(plain())));
        composing.solo_keys = Some(vec![Key::CapsLock]);
        assert!(takes_caps_lock(Some(&composing), &caps(plain())));
        // Shift・Ctrl・Alt を押していれば，大文字のロックをかけるキーのまま
        for modifiers in [
            Modifiers {
                shift: true,
                ..plain()
            },
            Modifiers {
                control: true,
                ..plain()
            },
            Modifiers {
                alt: true,
                ..plain()
            },
        ] {
            assert!(!takes_caps_lock(Some(&asked), &caps(modifiers)));
        }
        assert!(!takes_caps_lock(None, &caps(plain())));
        assert!(!takes_caps_lock(Some(&asked), &input(Key::Henkan, plain())));
    }

    #[test]
    fn 組み立て中だけ_alt_の英字と矢印を足して予約する() {
        let palette = KeyChord {
            key: Key::Character { text: "e".into() },
            modifiers: Modifiers {
                shift: false,
                control: true,
                alt: true,
            },
        };
        let alt = |key: Key| KeyChord {
            key,
            modifiers: Modifiers {
                shift: false,
                control: false,
                alt: true,
            },
        };
        let idle = vec![palette.clone()];
        // 入力していないときは表のキーだけ(アプリの Alt+F のメニューを奪わない)
        assert_eq!(chords_while(false, &idle), idle);
        let composing = chords_while(true, &idle);
        assert_eq!(composing.first(), Some(&palette));
        for key in [
            Key::Character { text: "a".into() },
            Key::Character { text: ";".into() },
            Key::Character { text: "8".into() },
            Key::Right,
            Key::Down,
            Key::Up,
        ] {
            assert!(composing.contains(&alt(key)));
        }
        // 予約できる数の上限(preserved::LIMIT の 64)に，表のキーの分の余裕を残す
        assert!(composing_chords().len() <= 48);
        // 表のキーと重なるものは 2 回入れない
        let overlapping = vec![alt(Key::Right)];
        let merged = chords_while(true, &overlapping);
        assert_eq!(
            merged
                .iter()
                .filter(|chord| **chord == alt(Key::Right))
                .count(),
            1
        );
    }

    #[test]
    fn 予約するのは_alt_の付いた表のキーだけ() {
        let alt = |control| Modifiers {
            shift: false,
            control,
            alt: true,
        };
        let idle = state(
            InputMode::Japanese,
            false,
            vec![
                KeyChord {
                    key: Key::Character { text: "E".into() },
                    modifiers: alt(true),
                },
                KeyChord {
                    key: Key::Character { text: "e".into() },
                    modifiers: alt(true),
                },
                KeyChord {
                    key: Key::Function { number: 10 },
                    modifiers: Modifiers {
                        control: true,
                        ..plain()
                    },
                },
                KeyChord {
                    key: Key::Kana,
                    modifiers: alt(false),
                },
            ],
        );
        assert!(
            preserved_chords(&idle)
                == Some(vec![
                    KeyChord {
                        key: Key::Character { text: "e".into() },
                        modifiers: alt(true),
                    },
                    KeyChord {
                        key: Key::Kana,
                        modifiers: alt(false),
                    },
                ])
        );
        let composing = state(InputMode::Japanese, true, vec![]);
        assert!(preserved_chords(&composing).is_none());
    }

    #[test]
    fn エンジンにつながっていなければ受け取らない() {
        assert!(!consumes(
            None,
            &input(Key::Character { text: "a".into() }, plain())
        ));
    }

    #[test]
    fn 組み立て中はすべて受け取る() {
        let composing = state(InputMode::Japanese, true, vec![]);
        assert!(consumes(Some(&composing), &input(Key::Left, plain())));
    }

    #[test]
    fn 日本語のモードでは修飾キーなしの文字を受け取る() {
        let idle = state(InputMode::Japanese, false, vec![]);
        assert!(consumes(
            Some(&idle),
            &input(Key::Character { text: "k".into() }, plain())
        ));
        let control = Modifiers {
            control: true,
            ..plain()
        };
        assert!(!consumes(
            Some(&idle),
            &input(Key::Character { text: "c".into() }, control)
        ));
        assert!(!consumes(Some(&idle), &input(Key::Left, plain())));
    }

    #[test]
    fn 英字のまま打つ入力方式では_入力していないときの数字と記号を受け取らない() {
        let character = |text: &str| input(Key::Character { text: text.into() }, plain());
        let mut idle = state(InputMode::Japanese, false, vec![]);
        assert!(consumes(Some(&idle), &character("1")));
        idle.consumes_only_letters = Some(true);
        for text in ["1", "!", "-", "/"] {
            assert!(!consumes(Some(&idle), &character(text)));
        }
        assert!(consumes(Some(&idle), &character("a")));
        assert!(consumes(Some(&idle), &character("A")));
        // 組み立て中は，英字を確定してから渡すので受け取る
        idle.is_composing = true;
        assert!(consumes(Some(&idle), &character("1")));
    }

    #[test]
    fn 英数のモードでは表のキーだけを受け取る() {
        let direct = state(
            InputMode::Direct,
            false,
            vec![
                KeyChord {
                    key: Key::HankakuZenkaku,
                    modifiers: plain(),
                },
                KeyChord {
                    key: Key::Character { text: "j".into() },
                    modifiers: Modifiers {
                        shift: true,
                        control: true,
                        alt: false,
                    },
                },
            ],
        );
        assert!(consumes(
            Some(&direct),
            &input(Key::HankakuZenkaku, plain())
        ));
        assert!(!consumes(
            Some(&direct),
            &input(Key::Character { text: "a".into() }, plain())
        ));
        let shifted = Modifiers {
            shift: true,
            control: true,
            alt: false,
        };
        assert!(consumes(
            Some(&direct),
            &input(Key::Character { text: "J".into() }, shifted)
        ));
    }

    #[test]
    fn ゲームの_enter_と_esc_はアプリに渡したあとで英数に戻す() {
        let chord = |key: Key| KeyChord {
            key,
            modifiers: plain(),
        };
        let mut idle = state(InputMode::Japanese, false, vec![]);
        // ゲームでない入力先では戻さない
        assert!(!returns_to_direct(Some(&idle), &input(Key::Enter, plain())));
        assert!(!returns_to_direct(None, &input(Key::Enter, plain())));
        idle.direct_after_keys = Some(vec![chord(Key::Enter), chord(Key::Escape)]);
        for key in [Key::Enter, Key::Escape] {
            let pressed = input(key, plain());
            assert!(returns_to_direct(Some(&idle), &pressed));
            assert!(!consumes(Some(&idle), &pressed));
        }
        assert!(!returns_to_direct(Some(&idle), &input(Key::Space, plain())));
        let shifted = Modifiers {
            shift: true,
            ..plain()
        };
        assert!(!returns_to_direct(Some(&idle), &input(Key::Enter, shifted)));
        // 組み立て中の Enter は確定なので，受け取って英数に戻さない
        idle.is_composing = true;
        assert!(!returns_to_direct(Some(&idle), &input(Key::Enter, plain())));
    }

    #[test]
    fn 離したことは_エンジンが頼んだときだけ知らせる() {
        let mut pending = state(InputMode::Japanese, true, vec![]);
        assert!(!wants_release(None));
        assert!(!wants_release(Some(&pending)));
        pending.wants_key_releases = Some(true);
        assert!(wants_release(Some(&pending)));
    }

    #[test]
    fn 英字でない文字の_shift_は数えない() {
        let idle = state(
            InputMode::Direct,
            false,
            vec![KeyChord {
                key: Key::Character { text: "!".into() },
                modifiers: Modifiers {
                    control: true,
                    ..plain()
                },
            }],
        );
        let pressed = Modifiers {
            shift: true,
            control: true,
            alt: false,
        };
        assert!(consumes(
            Some(&idle),
            &input(Key::Character { text: "!".into() }, pressed)
        ));
    }
}
