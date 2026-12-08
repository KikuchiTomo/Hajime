#![deny(unsafe_code)]

pub mod announce;
pub mod fonts;
pub mod geometry;
pub mod handwriting;
pub mod icon;
pub mod keys;
pub mod motion;
pub mod palette;
pub mod scene;
pub mod strings;
pub mod theme;

#[cfg(any(windows, target_os = "linux"))]
pub mod app;
