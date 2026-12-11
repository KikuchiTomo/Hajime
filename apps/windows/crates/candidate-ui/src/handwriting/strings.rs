#![forbid(unsafe_code)]

//! 手書きのウィンドウの文言．macOS の UIStrings.Features(handwritingTitle・handwritingClear・handwritingPrompt)と同じ

pub const TITLE: &str = "手書き入力";
pub const CLEAR: &str = "消去";
pub const PROMPT: &str = "ここに文字を書いてください";
#[cfg(not(target_os = "linux"))]
pub const NO_RECOGNIZER: &str = "日本語の手書き認識を利用できません";
/// Linux には OS の手書き認識が無いので，入れるもの(Zinnia と日本語のモデル)を伝える．候補の行(2 行まで)に収まる長さにする
#[cfg(target_os = "linux")]
pub const NO_RECOGNIZER: &str = "Zinnia と日本語の手書きモデルを入れてください";
