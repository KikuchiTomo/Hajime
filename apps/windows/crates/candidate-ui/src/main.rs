#![cfg_attr(windows, windows_subsystem = "windows")]
#![forbid(unsafe_code)]

fn main() {
    #[cfg(any(windows, target_os = "linux"))]
    candidate_ui::app::run();
}
