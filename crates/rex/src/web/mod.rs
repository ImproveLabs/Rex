//! WebAssembly backend: Rust in wasm calls a TypeScript platform half through wasm-bindgen imports.
mod call;
mod interop;
mod module;

pub use call::{AsyncCall, AsyncClosure, Closure, HeldAsyncClosure, HeldClosure, RexBuffer, SharedRef, Subscription};
pub use module::{Function, Host, HostCache, Kind, Module};