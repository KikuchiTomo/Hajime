//! 更新に失敗して巻き戻すとき，インストーラー(apps/windows/installer/hajime.wxs)が Windows Installer の中で直接呼ぶ処理．
//!
//! 新しい版のエンジンを止め，前の版のエンジンを始める．前の版は，止めたエンジンがまだ消え終わっていないと，もう動いていると見て
//! すぐ終わることがある．そのままでは，次にサインインするまで日本語を入力できないので，動き続けるまで始め直す

pub mod names;

#[cfg(windows)]
mod actions;
