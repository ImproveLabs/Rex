//! The Android backend: typed calls into the Kotlin modules Rexc created, through librexc-core's C table.
//!
//! Generated bindings (one struct per module, one method per `@Rexc` member) bind each member once with its
//! `shape#fingerprint` ([`Module::bind`]), then call it through a [`Call`]. Nothing here needs, loads or waits on
//! JavaScript. Rust gets the host from Kotlin as two numbers (`RexcHost.apiPointer`, `RexcHost.nativePointer`):
//! [`init`] keeps the first host for `Module::get()` and for closures and buffers made without one.

mod activity;
mod async_call;
pub mod buffer;
mod call;
pub mod closure;
mod host;
mod module;
mod shared_ref;
pub mod sys;

pub use crate::activity::{ActivityChange, ActivityId};
#[cfg_attr(feature = "mock", allow(unused_imports))]
pub(crate) use activity::on_activity;
pub use async_call::AsyncCall;
pub use async_call::Pending;
pub use buffer::RexcBuffer;
pub use call::{ArrayElement, Call, Outcome};
pub use closure::{pending_async_calls, AsyncClosure, Closure, ClosureArg, HeldAsyncClosure, HeldClosure};
pub use host::{api, check_abi, env, host, init, library_api, Host, HostCache};
pub use module::{Function, Kind, Module, Subscription};
pub use shared_ref::{SharedRef, SharedRefArg};

unsafe fn error_fields(data: *const u8, len: usize) -> Vec<u8> {
    if len == 0 {
        Vec::new()
    } else {
        std::slice::from_raw_parts(data, len).to_vec()
    }
}
