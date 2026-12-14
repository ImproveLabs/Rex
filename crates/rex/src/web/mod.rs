//! WebAssembly backend: Rust in wasm calls a TypeScript platform half through wasm-bindgen imports.
mod buffer_module;
mod call;
mod closures;
mod events;
mod export;
mod interop;
pub(crate) mod js_bridge;
mod module;

pub use buffer_module::{register_buffer, BufferMember, BufferModule};

pub use events::{emit, emit_bytes, subscribe as subscribe_event};
pub use export::web_invoke;
#[cfg(target_arch = "wasm32")]
pub use export::{rex_web_invoke, rex_web_invoke_async, rex_web_retain_closure};

pub use call::{AsyncCall, AsyncClosure, Closure, HeldAsyncClosure, HeldClosure, RexBuffer, SharedRef, Subscription};
pub use module::{Function, Host, HostCache, Kind, Module};