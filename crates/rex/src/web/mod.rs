//! WebAssembly backend: Rust in wasm calls a TypeScript platform half through wasm-bindgen imports.
mod call;
mod export;
mod interop;
mod js_bridge;
mod module;

pub use export::web_invoke;
#[cfg(target_arch = "wasm32")]
pub use export::rex_web_invoke;

pub use call::{AsyncCall, AsyncClosure, Closure, HeldAsyncClosure, HeldClosure, RexBuffer, SharedRef, Subscription};
pub use module::{Function, Host, HostCache, Kind, Module};