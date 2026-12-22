#![allow(unsafe_code)]

mod display_attribute;
mod edit_session;
mod exports;
mod factory;
mod guard;
mod hook;
mod ids;
mod input_scope;
mod keyboard;
mod langbar;
mod launch;
mod phonetic;
mod preserved;
mod registration;
mod text_service;
mod timer;
mod ui_element;
mod user_profile;

pub use user_profile::{add_to_user_input_methods, is_user_input_method};
