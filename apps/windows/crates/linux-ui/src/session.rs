//! デスクトップの設定(GSettings)と，D-Bus の呼び出し．入力メソッドの一覧の読み書きに使う
#![allow(unsafe_code)]

use crate::sys;
use std::ffi::{CStr, CString};

/// 呼び出しの返事を待つ時間(ミリ秒)．画面のスレッドから呼ぶので短くする
const TIMEOUT_MILLISECONDS: i32 = 1000;
/// GDBusCallFlags の G_DBUS_CALL_FLAGS_NONE と G_DBUS_CALL_FLAGS_NO_AUTO_START(動いていないものを起動しない)
const AUTO_START: i32 = 0;
const NO_AUTO_START: i32 = 1;

/// つなぐ D-Bus(値は GBusType)
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Bus {
    /// OS の設定．使うときに起動するものが多いので，動いていなければ起動する
    System = 1,
    /// 利用者のデスクトップ．動いていないものは，使っていないものとして扱い，起動しない
    Session = 2,
}

/// 受け渡す値．ここで使う型だけを扱い，ほかの型は Other にする
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Value {
    Text(String),
    Bool(bool),
    Tuple(Vec<Value>),
    /// 文字列の組の配列(a(ss))
    Pairs(Vec<(String, String)>),
    /// ほかの型の配列
    List(Vec<Value>),
    Other,
}

impl Value {
    /// 辞書(a{sv} など)から，名前の値を読む
    pub fn field(&self, name: &str) -> Option<&Self> {
        let Self::List(items) = self else {
            return None;
        };
        items.iter().find_map(|item| match item {
            Self::Tuple(pair) => match pair.as_slice() {
                [Self::Text(key), value] if key == name => Some(value),
                _ => None,
            },
            _ => None,
        })
    }
}

/// 持っている参照を，使い終わったら放す
struct Owned(*mut sys::GVariant);

impl Drop for Owned {
    fn drop(&mut self) {
        // SAFETY: 作ったときに参照を 1 つ持っている
        unsafe { sys::g_variant_unref(self.0) };
    }
}

impl Owned {
    /// 新しく作った(まだ誰も持っていない)値を持つ
    fn sink(value: *mut sys::GVariant) -> Option<Self> {
        // SAFETY: NULL でなければ生きている値
        (!value.is_null()).then(|| Self(unsafe { sys::g_variant_ref_sink(value) }))
    }

    fn text(&self) -> String {
        // SAFETY: 呼ぶ側が，型が s であることを確かめている．返る文字列は値が生きているあいだ有効
        unsafe {
            CStr::from_ptr(sys::g_variant_get_string(self.0, std::ptr::null_mut()))
                .to_string_lossy()
                .into_owned()
        }
    }

    fn children(&self) -> Vec<Owned> {
        // SAFETY: 呼ぶ側が，入れ物の型であることを確かめている．子は新しい参照で返る
        unsafe {
            (0..sys::g_variant_n_children(self.0))
                .map(|index| Owned(sys::g_variant_get_child_value(self.0, index)))
                .collect()
        }
    }

    fn read(&self) -> Value {
        // SAFETY: 値は生きている．返る文字列は値が生きているあいだ有効
        let kind = unsafe { CStr::from_ptr(sys::g_variant_get_type_string(self.0)) };
        let children = || self.children().iter().map(Owned::read).collect::<Vec<_>>();
        match kind.to_bytes() {
            b"s" => Value::Text(self.text()),
            // SAFETY: 型は b
            b"b" => Value::Bool(unsafe { sys::g_variant_get_boolean(self.0) } != 0),
            b"a(ss)" => Value::Pairs(
                children()
                    .into_iter()
                    .filter_map(|pair| match pair {
                        Value::Tuple(items) => match items.as_slice() {
                            [Value::Text(first), Value::Text(second)] => {
                                Some((first.clone(), second.clone()))
                            }
                            _ => None,
                        },
                        _ => None,
                    })
                    .collect(),
            ),
            // 中の値をそのまま返す
            b"v" => children().pop().unwrap_or(Value::Other),
            // 辞書の項目は，名前と値の組として返す
            [b'(' | b'{', ..] => Value::Tuple(children()),
            [b'a', ..] => Value::List(children()),
            _ => Value::Other,
        }
    }
}

impl Value {
    /// 途中に NUL のある文字列など，表せないものがあれば None
    fn build(&self) -> Option<Owned> {
        let tuple = |items: &[Owned]| {
            let pointers: Vec<_> = items.iter().map(|item| item.0).collect();
            // SAFETY: 子は生きていて，組は子の参照を自分で持つ
            Owned::sink(unsafe { sys::g_variant_new_tuple(pointers.as_ptr(), pointers.len()) })
        };
        let text = |text: &str| {
            let text = CString::new(text).ok()?;
            // SAFETY: text は呼び出しのあいだ有効(GLib が写す)
            Owned::sink(unsafe { sys::g_variant_new_string(text.as_ptr()) })
        };
        match self {
            Self::Text(value) => text(value),
            // SAFETY: 値を渡すだけ
            Self::Bool(value) => {
                Owned::sink(unsafe { sys::g_variant_new_boolean(i32::from(*value)) })
            }
            Self::Tuple(items) => {
                let items: Option<Vec<_>> = items.iter().map(Self::build).collect();
                tuple(&items?)
            }
            Self::Pairs(pairs) => {
                let items: Option<Vec<_>> = pairs
                    .iter()
                    .map(|(first, second)| tuple(&[text(first)?, text(second)?]))
                    .collect();
                let items = items?;
                let pointers: Vec<_> = items.iter().map(|item| item.0).collect();
                // SAFETY: 子は生きていて型は (ss)．配列は子の参照を自分で持つ
                Owned::sink(unsafe {
                    sys::g_variant_new_array(c"(ss)".as_ptr(), pointers.as_ptr(), pointers.len())
                })
            }
            Self::List(_) | Self::Other => None,
        }
    }
}

/// 開いた設定．使い終わったら放す
struct Settings(*mut sys::GSettings);

impl Drop for Settings {
    fn drop(&mut self) {
        // SAFETY: 作ったときの参照を持っている
        unsafe { sys::g_object_unref(self.0.cast()) };
    }
}

/// schema が入っていて key を持つなら，その設定を開く(g_settings_new は，無い schema でプロセスを止める)
fn settings(schema: &CStr, key: &CStr) -> Option<Settings> {
    // SAFETY: 文字列は呼び出しのあいだ有効．見つかった schema は使い終わったら放す
    unsafe {
        let source = sys::g_settings_schema_source_get_default();
        if source.is_null() {
            return None;
        }
        let found = sys::g_settings_schema_source_lookup(source, schema.as_ptr(), 1);
        if found.is_null() {
            return None;
        }
        let has_key = sys::g_settings_schema_has_key(found, key.as_ptr()) != 0;
        sys::g_settings_schema_unref(found);
        has_key.then(|| Settings(sys::g_settings_new(schema.as_ptr())))
    }
}

/// 設定の値を読む．設定が無ければ None
pub fn setting(schema: &CStr, key: &CStr) -> Option<Value> {
    let settings = settings(schema, key)?;
    // SAFETY: key があることは確かめてある．返る値は新しい参照
    let value = Owned(unsafe { sys::g_settings_get_value(settings.0, key.as_ptr()) });
    Some(value.read())
}

/// 設定に文字列の組の配列を書く．型が違うか書けなければ false
pub fn set_pairs(schema: &CStr, key: &CStr, pairs: &[(String, String)]) -> bool {
    // 今の値の型を確かめてから書く(型の違う値を渡すと，GLib がプロセスを止める)
    if !matches!(setting(schema, key), Some(Value::Pairs(_))) {
        return false;
    }
    let (Some(settings), Some(value)) =
        (settings(schema, key), Value::Pairs(pairs.to_vec()).build())
    else {
        return false;
    };
    // SAFETY: 設定と値は生きていて，型は合っている．sync は，書いた値が保存されるまで待つ
    unsafe {
        let written = sys::g_settings_set_value(settings.0, key.as_ptr(), value.0) != 0;
        sys::g_settings_sync();
        written
    }
}

/// D-Bus で呼ぶ相手
pub struct Service {
    pub bus: Bus,
    pub name: &'static CStr,
    pub path: &'static CStr,
    pub interface: &'static CStr,
}

impl Service {
    /// method を呼び，返事を待つ．失敗したら None
    pub fn call(&self, method: &CStr, arguments: &[Value]) -> Option<Vec<Value>> {
        let arguments = Value::Tuple(arguments.to_vec()).build()?;
        // SAFETY: 文字列と引数は呼び出しのあいだ有効．接続は使い終わったら放し，返事は新しい参照
        let reply = unsafe {
            let bus =
                sys::g_bus_get_sync(self.bus as i32, std::ptr::null_mut(), std::ptr::null_mut());
            if bus.is_null() {
                return None;
            }
            let reply = sys::g_dbus_connection_call_sync(
                bus,
                self.name.as_ptr(),
                self.path.as_ptr(),
                self.interface.as_ptr(),
                method.as_ptr(),
                arguments.0,
                std::ptr::null(),
                match self.bus {
                    Bus::System => AUTO_START,
                    Bus::Session => NO_AUTO_START,
                },
                TIMEOUT_MILLISECONDS,
                std::ptr::null_mut(),
                std::ptr::null_mut(),
            );
            sys::g_object_unref(bus);
            (!reply.is_null()).then(|| Owned(reply))
        }?;
        match reply.read() {
            Value::Tuple(values) => Some(values),
            _ => None,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn 値は組み立てて読み直しても同じ() {
        let pairs = vec![
            ("xkb".to_owned(), "jp".to_owned()),
            ("ibus".to_owned(), "hajime".to_owned()),
        ];
        for value in [
            Value::Text("既定 '\"".to_owned()),
            Value::Bool(true),
            Value::Pairs(pairs.clone()),
            Value::Pairs(Vec::new()),
            Value::Tuple(vec![Value::Text("us".to_owned()), Value::Pairs(pairs)]),
        ] {
            assert_eq!(value.build().unwrap().read(), value);
        }
        assert!(Value::Text("a\0b".to_owned()).build().is_none());
    }

    #[test]
    fn 辞書から名前の値を読む() {
        let pair = |name: &str, value| Value::Tuple(vec![Value::Text(name.to_owned()), value]);
        let keys = Value::List(vec![pair("0", Value::Text("Control+space".to_owned()))]);
        let config = Value::List(vec![
            pair("Hotkey", Value::Other),
            pair("Keys", keys.clone()),
        ]);
        assert_eq!(config.field("Keys"), Some(&keys));
        assert_eq!(config.field("None"), None);
        assert_eq!(Value::Other.field("Keys"), None);
    }

    #[test]
    fn 無い設定は読まず_書かない() {
        assert_eq!(setting(c"men.haji.none", c"sources"), None);
        assert!(!set_pairs(c"men.haji.none", c"sources", &[]));
    }
}
