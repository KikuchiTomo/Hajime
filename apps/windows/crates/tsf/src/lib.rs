#![deny(unsafe_code)]

pub mod after_tab;
pub mod filter;
pub mod handover;
pub mod hold;
pub mod icon;
pub mod install;
pub mod key;
pub mod late;
pub mod layout;
pub mod menu;
pub mod plan;
pub mod refusal;
pub mod remains;
pub mod solo;
pub mod wake;
pub mod window_anchor;

#[cfg(windows)]
mod com;

#[cfg(windows)]
pub use com::{add_to_user_input_methods, is_user_input_method};
