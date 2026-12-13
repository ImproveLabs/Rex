//! JavaScript calls to Rust modules. See REX.md section 16.
mod abi;
mod call;
mod conversion;
mod descriptor;
mod executor;
mod fingerprint;
mod listeners;
mod objects;
mod registration;
mod snapshot;
mod target;
mod task;
mod value;

#[doc(hidden)]
pub use abi::Api;
pub use call::{invoke, Call, JsError};
pub use conversion::{FromJs, ToJs};
pub use descriptor::{Member, Module};
pub use registration::register;
pub use value::{Key, Value};

pub use executor::{set_executor, Task};
pub use fingerprint::{Dependencies, Visit};
pub use listeners::Listener;
pub use objects::{Borrowed, Object};
pub use snapshot::Snapshot;
