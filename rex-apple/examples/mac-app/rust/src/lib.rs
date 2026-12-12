//! The Rust half of the Mac example. Swift's `main` calls `mac_app_rust_run`, which calls the Rex modules of the
//! executable (`AppInfo`, declared in `app-info`) and of the library target (`Counter`, declared in `declared.rs`):
//! sync members, a record event and an async member. The vtables are found through the static `extern "C"`
//! references that `#[rex::module]` generates, which the linker resolves; nothing is looked up by name at run time.

mod app_calls;
mod declared;
mod executor;
mod multiply;

pub use app_calls::mac_app_rust_run;
pub use declared::*;
pub use multiply::mac_app_rust_multiply;
