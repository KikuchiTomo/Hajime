//! インストーラー(apps/windows/installer/hajime.wxs)が，Windows Installer の中で直接呼ぶ処理．
//!
//! taskkill や cmd はコンソールのプログラムなので，動かすたびにウィンドウが一瞬前に出て，打っていたアプリから前面を奪う．
//! 奪われたまま戻らず，打った文字が別のアプリに入ることがある．ここから直接 Windows の関数を呼べば，ウィンドウもプロセスも作らない

pub mod names;

#[cfg(windows)]
mod actions;
