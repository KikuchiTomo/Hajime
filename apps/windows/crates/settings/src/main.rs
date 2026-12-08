#![cfg_attr(windows, windows_subsystem = "windows")]
#![forbid(unsafe_code)]

fn main() {
    #[cfg(any(windows, target_os = "linux"))]
    settings::app::run();
}
