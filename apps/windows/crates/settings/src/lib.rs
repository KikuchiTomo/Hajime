#![deny(unsafe_code)]

pub mod catalog;
pub mod commands;
pub mod demo;
pub mod dictionaries;
pub mod engine;
pub mod files;
pub mod keys;
pub mod layout;
pub mod linked;
pub mod list;
pub mod model;
pub mod notice;
pub mod notices;
pub mod onboarding;
pub mod options;
pub mod pages;
pub mod sample;
pub mod store;
pub mod strings;
pub mod sync;
pub mod targets;
pub mod template_reference;
pub mod themes;
pub mod ui;
pub mod update;
pub mod usage;
pub mod vocabulary;
pub mod wizard;

#[cfg(any(windows, target_os = "linux"))]
pub mod app;
