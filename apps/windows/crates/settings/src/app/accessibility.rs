#![forbid(unsafe_code)]

//! 読み上げ(スクリーンリーダー)に見せる要素の形．自分で描いた部品を，名前・役割・状態を持つ要素としてウィンドウが作る．
//! OS の読み上げの API に渡すのは ffi::uia(Windows は UI Automation．Linux はフォーカスのある部品を読み上げの知らせにする)

use super::ffi::os::HWND;

/// 要素の役割
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Role {
    Button,
    CheckBox,
    ComboBox,
    ListItem,
    List,
    Document,
    /// 打つ欄．中身と操作は標準の EDIT が受け持つ(Node::host)
    Edit,
    /// スライダー(値は Node::value の文字．矢印のキーで変える)
    Slider,
    /// 選ぶ印(選んでいるかは Node::selected)
    RadioButton,
}

/// 要素(ウィンドウが今の状態から作る)
#[derive(Debug, Clone, PartialEq)]
pub struct Node {
    /// ウィンドウの中で要素を見分ける番号
    pub id: i32,
    pub role: Role,
    pub name: String,
    /// 画面の中の位置(ピクセル．左・上・幅・高さ)
    pub rect: (i32, i32, i32, i32),
    pub enabled: bool,
    pub focused: bool,
    pub toggled: Option<bool>,
    pub expanded: Option<bool>,
    pub value: Option<String>,
    pub selected: Option<bool>,
    /// 要素の元になる標準のウィンドウ(打つ欄の EDIT)．値の読み書きなどはそのウィンドウが答える
    pub host: Option<HWND>,
    /// 親の要素の番号(表の List の行など)．None ならウィンドウの直下
    pub parent: Option<i32>,
}

/// 読み上げの側から頼まれる操作
// Linux ではまだ読み上げの API に渡していないので，操作を作る側が無い
#[cfg_attr(target_os = "linux", allow(dead_code))]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Act {
    Invoke,
    Toggle,
    Expand,
    Collapse,
    Select,
    Focus,
}

/// ウィンドウに要素を聞く・操作を頼む関数(ウィンドウが入れる)
// Linux ではまだ読み上げの API に渡していないので，関数を呼ぶ側が無い
#[cfg_attr(target_os = "linux", allow(dead_code))]
#[derive(Clone, Copy)]
pub struct Hooks {
    pub nodes: fn() -> Vec<Node>,
    pub act: fn(i32, Act),
}
