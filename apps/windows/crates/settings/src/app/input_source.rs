#![forbid(unsafe_code)]

//! 入れたあとに日本語を打てる状態になっているか(OS の入力ソースに Hajime IME があるか)と，その状態にする操作．
//! 初期設定ウィザードの終わりに，まだ打てない人だけに見せる．OS ごとの中身はこの trait の実装に置き，組み立ては system が決める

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

pub trait InputSource {
    /// 今の状態．画面のスレッドから，開いたとき・終えるとき・足したあとに呼ぶので，すぐ返す
    fn state(&self) -> InputState;
    /// 入力ソースに足して切り替える．できなければ false
    fn add(&self) -> bool;
    /// 入力ソースを切り替える OS のキー(「Super + Space」)．案内しない環境では None
    fn switch_key(&self) -> Option<&'static str> {
        None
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

/// この OS のもの
pub fn system() -> Box<dyn InputSource> {
    Box::new(Unchecked)
}
