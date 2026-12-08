#![cfg_attr(windows, windows_subsystem = "windows")]
#![forbid(unsafe_code)]

fn main() {
    #[cfg(all(any(windows, target_os = "linux"), feature = "window"))]
    candidate_ui::app::run();
}
