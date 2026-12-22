#![forbid(unsafe_code)]

//! 入力メソッドの一覧との通信(crate::input_source の Desktop)．GNOME は GSettings の入力ソースと，同梱の GNOME Shell の拡張，
//! Fcitx 5 は，Fcitx 5 の設定の画面と同じ D-Bus の口を使う(設定のファイルは直接書かない)

use crate::app::input_source::{switch_choices_for, InputSource, InputState, SwitchChoices};
use crate::input_source::{add, appended, status, Desktop, Framework, Status};
use crate::onboarding::values::SWITCH_CTRL_SPACE;
use crate::switch_keys::{xkb_keyboard, Keyboard};
use linux_ui::session::{set_pairs, setting, Bus, Service, Value};
use std::ffi::CStr;
use std::time::Duration;

/// IBus と Fcitx 5 での Hajime IME の名前
const ENGINE: &str = "hajime";
const SOURCES_SCHEMA: &CStr = c"org.gnome.desktop.input-sources";
const SOURCES_KEY: &CStr = c"sources";
/// 候補ウィンドウを出す GNOME Shell の拡張(45 以降の作りと，42〜44 の作り．GNOME Shell は自分の版に合うほうだけを動かす)
const EXTENSIONS: [&str; 2] = ["hajime-ime@haji.men", "hajime-ime-legacy@haji.men"];
/// 拡張が動きはじめ，加えた入力ソースを GNOME Shell が読むのを待つ回数と間隔
const SELECT_ATTEMPTS: u32 = 10;
const SELECT_INTERVAL: Duration = Duration::from_millis(200);

const SHELL_EXTENSIONS: Service = Service {
    bus: Bus::Session,
    name: c"org.gnome.Shell",
    path: c"/org/gnome/Shell",
    interface: c"org.gnome.Shell.Extensions",
};
const HAJIME_SHELL: Service = Service {
    bus: Bus::Session,
    name: c"men.haji.IME.Shell",
    path: c"/men/haji/IME/Shell",
    interface: c"men.haji.IME.Shell",
};
const FCITX: Service = Service {
    bus: Bus::Session,
    name: c"org.fcitx.Fcitx5",
    path: c"/controller",
    interface: c"org.fcitx.Fcitx.Controller1",
};
/// OS の言語とキーボードの設定(systemd)
const LOCALE: Service = Service {
    bus: Bus::System,
    name: c"org.freedesktop.locale1",
    path: c"/org/freedesktop/locale1",
    interface: c"org.freedesktop.DBus.Properties",
};

pub struct Session;

/// Fcitx 5 の入力メソッドのグループ
struct Group {
    name: String,
    layout: String,
    /// 入力メソッドの名前と，キーボードの配列(空なら，グループのもの)
    entries: Vec<(String, String)>,
}

/// Fcitx 5 の今のグループ．Fcitx 5 が動いていなければ None
fn fcitx_group() -> Option<Group> {
    let current = FCITX.call(c"CurrentInputMethodGroup", &[])?;
    let [Value::Text(name)] = current.as_slice() else {
        return None;
    };
    let information = FCITX.call(c"InputMethodGroupInfo", &[Value::Text(name.clone())])?;
    match information.as_slice() {
        [Value::Text(layout), Value::Pairs(entries)] => Some(Group {
            name: name.clone(),
            layout: layout.clone(),
            entries: entries.clone(),
        }),
        _ => None,
    }
}

/// OS に設定されているキーボードの配列．複数あれば初めのもの
fn system_layout() -> Option<String> {
    let read = |name: &str| {
        let arguments = ["org.freedesktop.locale1", name].map(|text| Value::Text(text.into()));
        let reply = LOCALE.call(c"Get", &arguments)?;
        match reply.as_slice() {
            [Value::Text(names)] => names.split(',').next().map(str::to_owned),
            _ => None,
        }
    };
    let layout = read("X11Layout")?;
    Some(match read("X11Variant") {
        Some(variant) if !variant.is_empty() => format!("{layout}+{variant}"),
        _ => layout,
    })
}

/// 設定されているキーボードの配列．Fcitx 5 は今のグループの配列(「us-dvorak」の形)，GNOME は入力ソースの初めの配列で，
/// 入力ソースに配列が無ければ，GNOME と同じく OS の配列を使う．分からなければ日本語のキーがあるものとして扱う
pub fn keyboard() -> Keyboard {
    let layout = match fcitx_group() {
        Some(group) => Some(group.layout.replacen('-', "+", 1)),
        None => match setting(SOURCES_SCHEMA, SOURCES_KEY) {
            Some(Value::Pairs(sources)) => sources
                .into_iter()
                .find(|(kind, _)| kind == "xkb")
                .map(|(_, id)| id),
            _ => None,
        }
        .or_else(system_layout),
    };
    xkb_keyboard(&layout.unwrap_or_default())
}

/// Fcitx 5 が，入力メソッドの切り替えに Ctrl + Space を使うか(既定．利用者が変えられる)
fn fcitx_uses_control_space() -> bool {
    let config = FCITX.call(
        c"GetConfig",
        &[Value::Text("fcitx://config/global".to_owned())],
    );
    let keys = config
        .as_deref()
        .and_then(|reply| reply.first()?.field("Hotkey")?.field("TriggerKeys"));
    matches!(keys, Some(Value::List(keys)) if keys.iter().any(|key| {
        matches!(key, Value::Tuple(pair)
            if pair.get(1) == Some(&Value::Text("Control+space".to_owned())))
    }))
}

impl InputSource for Session {
    fn state(&self) -> InputState {
        match status(self) {
            Status::Missing(_) | Status::Failed(_) => InputState::Missing,
            Status::Added(_) => InputState::Added,
            Status::NeedsLogin(_) => InputState::NeedsLogin,
            Status::Unknown => InputState::Unknown,
        }
    }

    fn add(&self) -> bool {
        !matches!(add(self), Status::Failed(_) | Status::Unknown)
    }

    fn switch_key(&self) -> Option<&'static str> {
        match self.framework()? {
            // GNOME の既定のキー
            Framework::Gnome => Some("Super + Space"),
            // Fcitx 5 は，アプリを開くたびに，グループの初めのもの(ふつうは英字のキーボード)から始まる
            Framework::Fcitx5 => fcitx_uses_control_space().then_some("Ctrl + Space"),
        }
    }

    fn switch_choices(&self) -> SwitchChoices {
        let mut choices = switch_choices_for(keyboard());
        // Fcitx 5 が先に受け取るキーは，入力モードの切り替えには使えない
        if self.framework() == Some(Framework::Fcitx5) && fcitx_uses_control_space() {
            choices.values.retain(|value| *value != SWITCH_CTRL_SPACE);
            choices.recommended = choices
                .recommended
                .filter(|value| choices.values.contains(value));
        }
        choices
    }
}

impl Desktop for Session {
    fn framework(&self) -> Option<Framework> {
        // GNOME でも Fcitx 5 を使っていれば，Fcitx 5 の一覧に加える
        if fcitx_group().is_some() {
            return Some(Framework::Fcitx5);
        }
        std::env::var("XDG_CURRENT_DESKTOP")
            .is_ok_and(|names| names.split(':').any(|name| name == "GNOME"))
            .then_some(Framework::Gnome)
    }

    fn contains(&self, framework: Framework) -> Option<bool> {
        match framework {
            Framework::Gnome => match setting(SOURCES_SCHEMA, SOURCES_KEY)? {
                Value::Pairs(sources) => Some(
                    sources
                        .iter()
                        .any(|(kind, id)| kind == "ibus" && id == ENGINE),
                ),
                _ => None,
            },
            Framework::Fcitx5 => {
                fcitx_group().map(|group| group.entries.iter().any(|(name, _)| name == ENGINE))
            }
        }
    }

    fn is_unknown(&self, framework: Framework) -> bool {
        match framework {
            // GNOME Shell は，入れた拡張をログインのときに見つける．知らない拡張には，空の情報を返す
            Framework::Gnome => EXTENSIONS.iter().all(|name| {
                let information =
                    SHELL_EXTENSIONS.call(c"GetExtensionInfo", &[Value::Text((*name).to_owned())]);
                matches!(information.as_deref(), Some([Value::List(fields)]) if fields.is_empty())
            }),
            Framework::Fcitx5 => {
                let methods = FCITX.call(c"AvailableInputMethods", &[]);
                let Some([Value::List(methods)]) = methods.as_deref() else {
                    return false;
                };
                let name = Value::Text(ENGINE.to_owned());
                !methods.iter().any(|method| {
                    matches!(method, Value::Tuple(fields) if fields.first() == Some(&name))
                })
            }
        }
    }

    fn append(&self, framework: Framework) -> bool {
        match framework {
            Framework::Gnome => match setting(SOURCES_SCHEMA, SOURCES_KEY) {
                Some(Value::Pairs(sources)) => set_pairs(
                    SOURCES_SCHEMA,
                    SOURCES_KEY,
                    &appended(sources, ("ibus", ENGINE)),
                ),
                _ => false,
            },
            Framework::Fcitx5 => fcitx_group().is_some_and(|group| {
                let arguments = [
                    Value::Text(group.name),
                    Value::Text(group.layout),
                    Value::Pairs(appended(group.entries, (ENGINE, ""))),
                ];
                FCITX.call(c"SetInputMethodGroupInfo", &arguments).is_some()
            }),
        }
    }

    fn select(&self, framework: Framework) {
        // 待つあいだ画面を止めない
        std::thread::spawn(move || match framework {
            Framework::Gnome => {
                for name in EXTENSIONS {
                    let _ =
                        SHELL_EXTENSIONS.call(c"EnableExtension", &[Value::Text(name.to_owned())]);
                }
                for _ in 0..SELECT_ATTEMPTS {
                    let selected = HAJIME_SHELL.call(c"SelectInputSource", &[]);
                    if selected.as_deref() == Some(&[Value::Bool(true)]) {
                        return;
                    }
                    std::thread::sleep(SELECT_INTERVAL);
                }
            }
            Framework::Fcitx5 => {
                let _ = FCITX.call(c"SetCurrentIM", &[Value::Text(ENGINE.to_owned())]);
            }
        });
    }
}
