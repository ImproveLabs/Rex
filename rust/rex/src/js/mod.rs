//! Synchronous JavaScript calls to Rust modules. See REX.md section 16.
mod abi;
mod call;
mod conversion;
mod descriptor;
mod registration;
mod value;

#[doc(hidden)]
pub use abi::Api;
pub use call::{invoke, Call};
pub use conversion::{FromJs, ToJs};
pub use descriptor::{Member, Module};
pub use registration::register;
pub use value::{Key, Value};
