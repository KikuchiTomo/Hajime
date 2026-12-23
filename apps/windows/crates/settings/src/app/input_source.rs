#![forbid(unsafe_code)]

//! 入れたあとに日本語を打てる状態になっているか(OS の入力ソースに Hajime IME があるか)と，その状態にする操作．
//! 初期設定ウィザードの終わりに，まだ打てない人だけに見せる．OS ごとの中身はこの trait の実装に置き，組み立ては system が決める

use crate::onboarding::values;

// 確かめる中身のある OS でだけ，すべての値を使う
#[allow(dead_code)]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum InputState {
    /// この環境では確かめられない(何も出さない)
    Unknown,
    /// 入力ソースにあり，打てる
    Added,
    /// 入力ソースにはあるが，ログインし直すまで打てない
    NeedsLogin,
    /// 入力ソースに無いので，打てない
    Missing,
}

impl InputState {
    /// まだ日本語を打てないか(案内を見せずに終えない)
    pub fn needs_guide(self) -> bool {
        matches!(self, Self::NeedsLogin | Self::Missing)
    }
}

/// 入力モードの切り替えキーの選択肢(onboarding::values の SWITCH_…)
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SwitchChoices {
    /// 出す順
    pub values: Vec<&'static str>,
    /// 製品の既定のキーがキーボードに無いときに勧めるもの．None なら製品の既定
    pub recommended: Option<&'static str>,
}

/// キーボードについて分かっていることから，選択肢を決める(switch_keys)
#[cfg(any(windows, target_os = "linux"))]
pub fn switch_choices_for(keyboard: crate::switch_keys::Keyboard) -> SwitchChoices {
    use crate::switch_keys::{choices, SwitchKey};
    let value = |key| match key {
        SwitchKey::Separate => values::SWITCH_SEPARATE,
        SwitchKey::Single => values::SWITCH_SINGLE,
        SwitchKey::Alt => values::SWITCH_ALT,
        SwitchKey::ControlSpace => values::SWITCH_CTRL_SPACE,
    };
    let choices = choices(keyboard);
    SwitchChoices {
        values: choices.keys.into_iter().map(value).collect(),
        recommended: choices.recommended.map(value),
    }
}

pub trait InputSource {
    /// 今の状態．画面のスレッドから，開いたとき・終えるとき・足したあとに呼ぶので，すぐ返す
    fn state(&self) -> InputState;
    /// 入力ソースに足して切り替える．できなければ false
    fn add(&self) -> bool;
    /// 入力ソースを切り替える OS のキー(「Super + Space」)．案内しない環境では None
    fn switch_key(&self) -> Option<&'static str> {
        None
    }
    /// 使えるキーボードに合わせた，入力モードの切り替えキーの選択肢
    fn switch_choices(&self) -> SwitchChoices {
        SwitchChoices {
            values: vec![values::SWITCH_SEPARATE, values::SWITCH_SINGLE],
            recommended: None,
        }
    }
}

/// 何も案内しないもの(確かめ方の無い環境と，見本の値で開いた画面)
pub struct Unchecked;

impl InputSource for Unchecked {
    fn state(&self) -> InputState {
        InputState::Unknown
    }

    fn add(&self) -> bool {
        false
    }
}

/// Windows の入力方式の一覧．初めて開いたときに自動で加える(ffi::add_input_method_once)ので，無いのは利用者が外したか，加えられなかったとき
#[cfg(windows)]
struct InputMethods;

#[cfg(windows)]
impl InputSource for InputMethods {
    fn state(&self) -> InputState {
        match hajime_tsf::is_user_input_method() {
            Some(true) => InputState::Added,
            Some(false) => InputState::Missing,
            None => InputState::Unknown,
        }
    }

    fn add(&self) -> bool {
        hajime_tsf::add_to_user_input_methods()
    }

    fn switch_key(&self) -> Option<&'static str> {
        Some("Windows + Space")
    }

    fn switch_choices(&self) -> SwitchChoices {
        switch_choices_for(super::ffi::keyboard::keyboard())
    }
}

/// この OS のもの
#[cfg(target_os = "linux")]
pub fn system() -> Box<dyn InputSource> {
    Box::new(super::ffi::input_source::Session)
}

/// この OS のもの
#[cfg(windows)]
pub fn system() -> Box<dyn InputSource> {
    Box::new(InputMethods)
}
