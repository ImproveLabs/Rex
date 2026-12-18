//! The Apple backend: the generated Rust API of Swift `@RexcModule` classes calls these.
//!
//! Each Swift module exports one C symbol, `rexc_apple_<Class>_vtable`, returning a [`VTable`]: one C function pointer
//! per callable member and a fingerprint per member or event. The generated code binds the vtable
//! once ([`Module::bind`]), which checks the fingerprints from the declarations and names the first
//! member that differs, so a stale binding fails at startup instead of calling a function with the wrong arguments.
//!
//! Values cross in Expo's binary format ([`crate::codec`]), except for members whose arguments and result are all
//! scalars (the `direct` ABI), which the generated code calls with C values.

mod async_call;
pub mod buffer;
mod closures;
mod module;
mod rexc_buf;
mod rexc_core;
mod shared_ref;
mod status;
mod vtable;

pub use async_call::AsyncCall;
pub use buffer::RexcBuffer;
pub use closures::{set_spawner, AsyncClosure, Closure, HeldAsyncClosure, HeldClosure, Task, REXC_DROPPED};
pub use module::{Entry, Module, Subscription};
pub use rexc_buf::RexcBuf;
pub use shared_ref::{lend, SharedRef, SharedRefArg};
pub use status::{REXC_CANCELLED, REXC_DECODE_ERROR, REXC_ERROR, REXC_OK};
pub use vtable::{Abi, AsyncThunk, BufferThunk, CompleteFn, Kind, MemberEntry, VTable, ABI_VERSION, MAIN_ACTOR};
