//! 本物のエンジン(hajime-engine-host)と確かめる．エンジンを動かし，同じ XDG_RUNTIME_DIR を渡して
//! `cargo test -- --ignored` で動かす(CI ではエンジンを動かさないので飛ばす)

use hajime_fcitx5_bridge::{Bridge, Display, KeyPress};
use ipc::{FieldContext, Key, Modifiers};
use std::time::{Duration, Instant};

fn context() -> FieldContext {
    FieldContext {
        application_id: Some("org.example.editor".into()),
        is_secure: false,
        preceding_text: None,
        caret: None,
        can_replace_preceding_text: None,
        can_show_menu: None,
        can_send_keys: None,
        can_request_word_registration: None,
        target: None,
        is_private: None,
        app_draws_candidates: None,
        window_id: None,
    }
}

const PLAIN: Modifiers = Modifiers {
    shift: false,
    control: false,
    alt: false,
};

#[test]
#[ignore = "エンジン(hajime-engine-host)を動かしてから --ignored で動かす"]
fn キーを打つと入力中の文字が返り_変換すると候補の一覧が届き_確定できる() {
    let mut bridge = Bridge::new(None).unwrap();
    // Fcitx 5 の候補の一覧に出すセッション(候補の指示がこのブリッジに届く)
    let display = Display::Client;
    for character in "kyouhaiitenkidesu".chars() {
        assert!(bridge.key(
            display,
            Key::Character {
                text: character.to_string()
            },
            PLAIN,
            false,
            KeyPress::default(),
            context()
        ));
    }
    assert!(bridge
        .preedit()
        .is_some_and(|preedit| !preedit.text().is_empty()));
    assert!(bridge.key(
        display,
        Key::Space,
        PLAIN,
        false,
        KeyPress::default(),
        context()
    ));
    let deadline = Instant::now() + Duration::from_secs(5);
    let mut candidates = Vec::new();
    while candidates.is_empty() && Instant::now() < deadline {
        std::thread::sleep(Duration::from_millis(50));
        candidates = bridge.load_panel_now();
    }
    assert!(!candidates.is_empty());
    assert!(bridge.key(
        display,
        Key::Enter,
        PLAIN,
        false,
        KeyPress::default(),
        context()
    ));
    assert_eq!(bridge.commit_text(), "今日はいい天気です");
}
