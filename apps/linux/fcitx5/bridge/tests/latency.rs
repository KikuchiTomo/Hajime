//! Linux の経路(ブリッジとエンジンのあいだの通信)の時間を，製品のエンジン(hajime-engine-host)で測る．
//! エンジンの置き場所(HAJIME_BENCH_ENGINE)と，打つ文のファイル(HAJIME_BENCH_SENTENCES．
//! `core` の `--typing-latency` と同じ形)を渡し，XDG_RUNTIME_DIR を空のフォルダにして，
//! `cargo test --release --test latency -- --ignored --nocapture` で動かす(CI では動かさない)
//!
//! 打つ間隔は HAJIME_BENCH_INTERVAL(ミリ秒．既定 170)．打鍵の合間には，エンジンが頼んだ時刻に wake を送る(アドオンと同じ)

use hajime_fcitx5_bridge::{Bridge, Display, KeyPress};
use ipc::{FieldContext, Key, Modifiers};
use std::path::PathBuf;
use std::time::{Duration, Instant};

const PLAIN: Modifiers = Modifiers {
    shift: false,
    control: false,
    alt: false,
};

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

fn engine() -> PathBuf {
    std::env::var_os("HAJIME_BENCH_ENGINE")
        .map(PathBuf::from)
        .unwrap_or_default()
}

fn key(bridge: &mut Bridge, key: Key) -> Duration {
    let start = Instant::now();
    bridge.key(
        Display::Client,
        key,
        PLAIN,
        false,
        KeyPress::default(),
        context(),
    );
    start.elapsed()
}

fn connect() -> (Bridge, Instant) {
    let start = Instant::now();
    loop {
        if let Ok(bridge) = Bridge::new(Some(&engine())) {
            return (bridge, start);
        }
        std::thread::sleep(Duration::from_millis(5));
    }
}

fn percentile(values: &mut [f64], fraction: f64) -> f64 {
    if values.is_empty() {
        return 0.0;
    }
    values.sort_by(|a, b| a.total_cmp(b));
    let index = ((values.len() as f64 - 1.0) * fraction).round() as usize;
    values[index]
}

fn report(name: &str, values: &mut [f64], limit: f64) {
    let over = values.iter().filter(|value| **value >= limit).count();
    println!(
        "{name}\t{}回\t中央値 {:.2} ms\t95% {:.2} ms\t99% {:.2} ms\t最大 {:.2} ms\t{limit} ms 以上 {over} 回",
        values.len(),
        percentile(values, 0.5),
        percentile(values, 0.95),
        percentile(values, 0.99),
        percentile(values, 1.0),
    );
}

fn ms(duration: Duration) -> f64 {
    duration.as_secs_f64() * 1000.0
}

/// 起動: エンジンを起こして，最初のキーを受け取るまでと，最初の Space の候補が届くまで
#[test]
#[ignore = "エンジンを起こして測る"]
fn startup() {
    let (mut bridge, start) = connect();
    let connected = start.elapsed();
    // エンジンが受け取れるようになるまで，最初のキーを送り直す
    let limit = Duration::from_secs(
        std::env::var("HAJIME_BENCH_STARTUP_LIMIT")
            .ok()
            .and_then(|value| value.parse().ok())
            .unwrap_or(60),
    );
    let (mut attempts, mut slow, mut instant) = (0u32, 0u32, 0u32);
    let first_key = loop {
        let sent = Instant::now();
        let handled = bridge.key(
            Display::Client,
            Key::Character { text: "k".into() },
            PLAIN,
            false,
            KeyPress::default(),
            context(),
        );
        attempts += 1;
        // 50 ms の打ち切りまで返事が来なかった回と，すぐ「受け取らない」と返った回を分けて数える
        match sent.elapsed() {
            elapsed if elapsed >= Duration::from_millis(45) => slow += 1,
            elapsed if elapsed < Duration::from_millis(10) => instant += 1,
            _ => {}
        }
        if handled {
            break start.elapsed();
        }
        // アドオンと同じに，エンジンが頼んだ時刻に wake を送る(遅れた返事を受け取る．送らないと，遅れたキーが溜まって受け取られなくなる)
        if bridge.wake_after_milliseconds().is_some() {
            bridge.wake(Display::Client, context());
        }
        if start.elapsed() > limit {
            println!(
                "起動\t{} 秒たっても最初のキーを受け取らない: 送った {attempts} 回のうち，50 ms の打ち切りまで返事なし {slow} 回，10 ms 以内に「受け取らない」 {instant} 回",
                limit.as_secs()
            );
            return;
        }
        std::thread::sleep(Duration::from_millis(
            std::env::var("HAJIME_BENCH_RETRY")
                .ok()
                .and_then(|value| value.parse().ok())
                .unwrap_or(5),
        ));
    };
    println!("起動\t最初のキーまでに送った {attempts} 回のうち，打ち切り {slow} 回，すぐ返った {instant} 回");
    for character in "youhaiitenki".chars() {
        key(
            &mut bridge,
            Key::Character {
                text: character.to_string(),
            },
        );
    }
    // 返事の遅れた分が片付くまで待つ(辞書とモデルを読み込むあいだ，キーの返事は遅れる)
    let settled = Instant::now();
    loop {
        bridge.wake(Display::Client, context());
        if bridge.wake_after_milliseconds().is_none() || settled.elapsed() > Duration::from_secs(20)
        {
            break;
        }
        std::thread::sleep(Duration::from_millis(10));
    }
    let ready = start.elapsed();
    let space = Instant::now();
    key(&mut bridge, Key::Space);
    let mut candidates = Vec::new();
    while candidates.is_empty() && space.elapsed() < Duration::from_secs(10) {
        std::thread::sleep(Duration::from_millis(1));
        candidates = bridge.load_panel_now();
    }
    println!(
        "起動\t通信がつながるまで {:.0} ms\t最初のキーを受け取るまで {:.0} ms\t返事の遅れが片付くまで {:.0} ms\t片付いてから最初の Space の候補が届くまで {:.0} ms ({}件)",
        ms(connected),
        ms(first_key),
        ms(ready),
        ms(space.elapsed()),
        candidates.len()
    );
}

/// 文を決まった間隔で打つ．キー・Space・Enter・wake の時間を数える
#[test]
#[ignore = "エンジンを起こして測る"]
fn typing() {
    let path = std::env::var("HAJIME_BENCH_SENTENCES").expect("HAJIME_BENCH_SENTENCES");
    let interval = Duration::from_millis(
        std::env::var("HAJIME_BENCH_INTERVAL")
            .ok()
            .and_then(|value| value.parse().ok())
            .unwrap_or(170),
    );
    let repeat: usize = std::env::var("HAJIME_BENCH_REPEAT")
        .ok()
        .and_then(|value| value.parse().ok())
        .unwrap_or(1);
    let text = std::fs::read_to_string(path).unwrap();
    let lines: Vec<&str> = text
        .lines()
        .filter(|line| !line.is_empty() && !line.starts_with('#'))
        .collect();
    let (mut bridge, _) = connect();
    bridge.activate(Display::Client, context());
    // 辞書とモデルを読み込ませる 1 文は数えない
    for character in "kyouhaiitenkidesu".chars() {
        key(
            &mut bridge,
            Key::Character {
                text: character.to_string(),
            },
        );
    }
    // 辞書とモデルの読み込みなど，起動の処理が片付くまで待つ(HAJIME_BENCH_SETTLE=0 なら 1.5 秒だけ)
    let settle = std::env::var("HAJIME_BENCH_SETTLE")
        .map(|value| value != "0")
        .unwrap_or(true);
    let settled = Instant::now();
    std::thread::sleep(Duration::from_millis(1500));
    while settle && settled.elapsed() < Duration::from_secs(90) {
        bridge.wake(Display::Client, context());
        if bridge.wake_after_milliseconds().is_none() {
            break;
        }
        std::thread::sleep(Duration::from_millis(10));
    }
    println!(
        "起動の処理が片付くまで {:.1} 秒",
        settled.elapsed().as_secs_f64()
    );
    bridge.wake(Display::Client, context());
    key(&mut bridge, Key::Enter);
    std::thread::sleep(Duration::from_millis(500));

    let (mut keys, mut spaces, mut space_panels, mut enters, mut wakes) =
        (vec![], vec![], vec![], vec![], vec![]);
    for _ in 0..repeat {
        for line in &lines {
            let mut next_wake: Option<Instant> = None;
            let mut next_key = Instant::now();
            let mut pending_pause = false;
            let mut last_sent = Instant::now();
            for character in line.chars() {
                if character == '|' {
                    pending_pause = true;
                    continue;
                }
                // 次のキーの時刻まで待ち，エンジンが頼んだ時刻には wake を送る
                let due = if pending_pause {
                    Instant::now() + Duration::from_millis(700)
                } else {
                    next_key
                };
                pending_pause = false;
                loop {
                    let wake = next_wake.filter(|wake| *wake < due);
                    let target = wake.unwrap_or(due);
                    let now = Instant::now();
                    if target > now {
                        std::thread::sleep(target - now);
                    }
                    if wake.is_none() {
                        break;
                    }
                    let start = Instant::now();
                    bridge.wake(Display::Client, context());
                    wakes.push(ms(start.elapsed()));
                    next_wake = bridge
                        .wake_after_milliseconds()
                        .map(|after| Instant::now() + Duration::from_millis(after as u64));
                }
                let is_space = character == ' ';
                let elapsed = if is_space {
                    key(&mut bridge, Key::Space)
                } else {
                    key(
                        &mut bridge,
                        Key::Character {
                            text: character.to_string(),
                        },
                    )
                };
                let sent = Instant::now() - elapsed;
                if is_space {
                    spaces.push(ms(elapsed));
                    let mut candidates = bridge.load_panel_now();
                    let mut wake_at = bridge
                        .wake_after_milliseconds()
                        .map(|after| Instant::now() + Duration::from_millis(after as u64));
                    while candidates.is_empty() && sent.elapsed() < Duration::from_secs(5) {
                        std::thread::sleep(Duration::from_millis(1));
                        // アドオンと同じに，エンジンが頼んだ時刻に wake を送る
                        if wake_at.is_some_and(|at| at <= Instant::now()) {
                            let start = Instant::now();
                            bridge.wake(Display::Client, context());
                            wakes.push(ms(start.elapsed()));
                            wake_at = bridge
                                .wake_after_milliseconds()
                                .map(|after| Instant::now() + Duration::from_millis(after as u64));
                        }
                        candidates = bridge.load_panel_now();
                    }
                    space_panels.push(ms(sent.elapsed()));
                } else {
                    keys.push(ms(elapsed));
                    if ms(elapsed) >= 50.0 {
                        println!(
                            "遅いキー {character} {:.1} ms (前のキーから {:.0} ms)",
                            ms(elapsed),
                            ms(sent.duration_since(last_sent))
                        );
                    }
                }
                last_sent = sent;
                next_wake = bridge
                    .wake_after_milliseconds()
                    .map(|after| Instant::now() + Duration::from_millis(after as u64));
                next_key = Instant::now() + interval;
            }
            enters.push(ms(key(&mut bridge, Key::Enter)));
            std::thread::sleep(Duration::from_millis(200));
        }
    }
    println!(
        "間隔 {} ms  文 {} x {}",
        interval.as_millis(),
        lines.len(),
        repeat
    );
    report("キー(送ってから返事まで)", &mut keys, 50.0);
    report("Space(送ってから返事まで)", &mut spaces, 250.0);
    report(
        "Space(送ってから候補の一覧が届くまで)",
        &mut space_panels,
        250.0,
    );
    report("Enter(送ってから返事まで)", &mut enters, 50.0);
    report("wake(合間)", &mut wakes, 50.0);
}

/// 起動直後に，決まった間隔(HAJIME_BENCH_INTERVAL．ミリ秒)で文を打ち，確定した文字を出す．間隔を変えても確定した文が同じことを確かめる
/// (キーを失わず，順番も変えないこと．エンジンが読み込み中でも)．エンジンは起動した直後のものを使う
#[test]
#[ignore = "エンジンを起こして測る"]
fn flood_commit() {
    let interval = Duration::from_millis(
        std::env::var("HAJIME_BENCH_INTERVAL")
            .ok()
            .and_then(|value| value.parse().ok())
            .unwrap_or(5),
    );
    let (mut bridge, start) = connect();
    // エンジンが受け取れるようになるまで，「k」を送って取り消す(その前に打つと，キーがアプリに渡って比べられない)．
    // 受け取れた直後は，エンジンはまだ読み込みの途中で，遅れた返事が出やすい
    loop {
        let handled = bridge.key(
            Display::Client,
            Key::Character { text: "k".into() },
            PLAIN,
            false,
            KeyPress::default(),
            context(),
        );
        if handled {
            break;
        }
        if bridge.wake_after_milliseconds().is_some() {
            bridge.wake(Display::Client, context());
        }
        if start.elapsed() > Duration::from_secs(120) {
            println!("確定\t(エンジンが受け取らない)");
            return;
        }
        std::thread::sleep(Duration::from_millis(20));
    }
    // 取り消しの Escape が処理されるまで待つ
    bridge.key(
        Display::Client,
        Key::Escape,
        PLAIN,
        false,
        KeyPress::default(),
        context(),
    );
    for _ in 0..200 {
        if bridge.wake_after_milliseconds().is_none() {
            break;
        }
        bridge.wake(Display::Client, context());
        std::thread::sleep(Duration::from_millis(10));
    }
    let mut committed = String::new();
    fn take(committed: &mut String, bridge: &Bridge) {
        committed.push_str(&bridge.commit_text());
    }
    let mut passed = 0usize;
    let mut pump = |bridge: &mut Bridge, key: Option<Key>| match key {
        Some(key) => {
            let handled = bridge.key(
                Display::Client,
                key,
                PLAIN,
                false,
                KeyPress::default(),
                context(),
            );
            if !handled {
                passed += 1;
            }
        }
        None => bridge.wake(Display::Client, context()),
    };
    let mut next_wake: Option<Instant> = None;
    let text = "kyouhaiitenkidesune";
    let mut keys: Vec<Key> = text
        .chars()
        .map(|character| Key::Character {
            text: character.to_string(),
        })
        .collect();
    keys.push(Key::Enter);
    for key in keys {
        let due = Instant::now() + interval;
        // 次のキーまでのあいだ，エンジンが頼んだ時刻に wake を送る(アドオンと同じ)
        while Instant::now() < due {
            if next_wake.is_some_and(|wake| wake <= Instant::now()) {
                pump(&mut bridge, None);
                take(&mut committed, &bridge);
                next_wake = bridge
                    .wake_after_milliseconds()
                    .map(|after| Instant::now() + Duration::from_millis(u64::from(after)));
            }
            std::thread::sleep(Duration::from_millis(1));
        }
        pump(&mut bridge, Some(key));
        take(&mut committed, &bridge);
        next_wake = bridge
            .wake_after_milliseconds()
            .map(|after| Instant::now() + Duration::from_millis(u64::from(after)));
    }
    // 返事が片付くまで wake を送り続ける(確定した文が 3 秒変わらなくなったら終わり)
    let typed = Instant::now();
    let mut changed = typed;
    let mut length = committed.len();
    while typed.elapsed() < Duration::from_secs(120) {
        pump(&mut bridge, None);
        take(&mut committed, &bridge);
        if committed.len() != length {
            length = committed.len();
            changed = Instant::now();
        }
        if !committed.is_empty() && changed.elapsed() > Duration::from_secs(3) {
            break;
        }
        std::thread::sleep(Duration::from_millis(10));
    }
    let settled = changed.duration_since(typed);
    println!(
        "確定\t{}\t(アプリに渡ったキー {} 個．打ち終えてから確定が出そろうまで {:.0} ms)",
        committed,
        passed,
        ms(settled)
    );
}
