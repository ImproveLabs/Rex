//! Rex from Rust: typed calls into the Kotlin and Swift modules of Expo Modules 2.0, with no JavaScript in the process.
//!
//! A Rust caller depends on this crate on every platform and declares each module as a trait (`#[rex::module]`), which
//! expands to one struct per module and one method per member. The same call site compiles for Android and for Apple
//! platforms; only the target differs:
//!
//! ```ignore
//! let sum = Counter::get().add(1, 2)?;
//! ```
//!
//! Two backends, chosen by the target, never by a feature you could forget:
//!
//! - [`apple`] on Apple targets: each Swift module exports a C vtable (`rex_apple_<Class>_vtable`) that this crate
//!   binds once, finding each member by name and checking its fingerprint against the declaration ([`wire`]).
//! - [`android`] everywhere else: the Kotlin modules that Rex's host created, called through librex-core's C table
//!   (`rex_api`), which Kotlin hands to Rust as two numbers. The `jvm` feature selects it on an Apple host too, for
//!   tests that run the Kotlin modules on a desktop JVM.
//!
//! What is the same on both: the values and their byte layout (Expo's binary format, [`codec`]), [`Error`], the
//! closures Rust passes ([`Closure`], [`AsyncClosure`]), async calls ([`AsyncCall`]), event [`Subscription`]s and
//! shared memory ([`RexBuffer`], with views from [`rex_buffer`]). What differs stays visible: activity scoping exists
//! only on Android ([`ActivityId`] names an activity on every backend); a member isolated to Swift's `@MainActor` says so in its docs; and a
//! buffer view is read directly on Apple, while on Android a view of more than a few fields should be read through a
//! snapshot (see DESIGN.md, "Buffers").

mod activity;
mod backend;
mod bound;
mod closure;
pub mod codec;
mod error;
mod executor;
pub mod wire;

pub use activity::{on_activity, ActivityChange, ActivityId};
pub use backend::BACKEND;
pub use bound::Bound;
pub use closure::{Args, AsyncCallable, BoxFuture, Callable, MAX_CLOSURE_ARGUMENTS};
pub use codec::{decode_all, Date, Decode, Encode, Reader, Url, Writer};
pub(crate) use error::panic_message;
pub use error::{Error, ErrorKind, Result};
pub use executor::{block_on, poll_once};
/// Layouts and views over shared memory (`rex_buffer::layout!`).
pub use rex_buffer;
/// A module declared as a Rust trait (`rex-macros`).
pub use rex_macros::{module, Enum, Record, Union};
pub use wire::Wire;

#[cfg(all(target_vendor = "apple", not(feature = "jvm")))]
pub mod apple;
#[cfg(all(target_vendor = "apple", not(feature = "jvm")))]
pub use apple::{AsyncCall, AsyncClosure, Closure, HeldAsyncClosure, HeldClosure, RexBuffer, SharedRef, Subscription};

/// Mocks of modules, for tests with no Swift or Kotlin built: of every module with the `mock` feature, and of a module
/// wherever its platform can't run (a Kotlin module on the Apple backend, a Swift one on Android).
pub mod mock;
/// Buffer blocks in Rust, for a mock build on either backend.
#[cfg(feature = "mock")]
mod mock_blocks;

#[cfg(not(all(target_vendor = "apple", not(feature = "jvm"))))]
pub mod android;
#[cfg(not(all(target_vendor = "apple", not(feature = "jvm"))))]
pub use android::{
    AsyncCall, AsyncClosure, Closure, HeldAsyncClosure, HeldClosure, RexBuffer, SharedRef, Subscription,
};

/// The items inside, on the Apple backend only; nothing elsewhere. Generated code uses it for what only Swift
/// modules have (a vtable symbol, a main-actor member), and for each platform's half of a method body.
#[cfg(all(target_vendor = "apple", not(feature = "jvm")))]
#[macro_export]
macro_rules! on_apple {
    ($($body:tt)*) => { $($body)* };
}

#[cfg(not(all(target_vendor = "apple", not(feature = "jvm"))))]
#[macro_export]
macro_rules! on_apple {
    ($($body:tt)*) => {};
}

/// The items or statements inside when the Apple backend calls the Swift modules (no `mock` feature); nothing with
/// `mock`. Generated code puts the vtable binding and each member's call in it.
#[cfg(not(feature = "mock"))]
#[macro_export]
macro_rules! apple_native {
    ($($body:tt)*) => { $($body)* };
}

#[cfg(feature = "mock")]
#[macro_export]
macro_rules! apple_native {
    ($($body:tt)*) => {};
}

/// The items or statements inside when the Apple backend calls mocks (the `mock` feature, [`mock`]); nothing
/// without it. Generated code puts each module's `<Module>Mock` trait and the calls to it in it.
#[cfg(feature = "mock")]
#[macro_export]
macro_rules! apple_mock {
    ($($body:tt)*) => { $($body)* };
}

#[cfg(not(feature = "mock"))]
#[macro_export]
macro_rules! apple_mock {
    ($($body:tt)*) => {};
}

/// The items or statements inside when the generated API of a Kotlin module calls Kotlin: on the Android backend,
/// without the `mock` feature. Generated code puts the binding and each member's call in it.
#[cfg(all(not(all(target_vendor = "apple", not(feature = "jvm"))), not(feature = "mock")))]
#[macro_export]
macro_rules! kotlin_native {
    ($($body:tt)*) => { $($body)* };
}

#[cfg(not(all(not(all(target_vendor = "apple", not(feature = "jvm"))), not(feature = "mock"))))]
#[macro_export]
macro_rules! kotlin_native {
    ($($body:tt)*) => {};
}

/// The items or statements inside when the generated API of a Kotlin module calls a mock ([`mock`]): with the `mock`
/// feature, and on the Apple backend, where no Kotlin runs. Generated code puts each module's `<Module>Mock` trait
/// and the calls to it in it.
#[cfg(not(all(not(all(target_vendor = "apple", not(feature = "jvm"))), not(feature = "mock"))))]
#[macro_export]
macro_rules! kotlin_mock {
    ($($body:tt)*) => { $($body)* };
}

#[cfg(all(not(all(target_vendor = "apple", not(feature = "jvm"))), not(feature = "mock")))]
#[macro_export]
macro_rules! kotlin_mock {
    ($($body:tt)*) => {};
}

/// The items inside, on the Android (JNI) backend only; nothing elsewhere.
#[cfg(not(all(target_vendor = "apple", not(feature = "jvm"))))]
#[macro_export]
macro_rules! on_android {
    ($($body:tt)*) => { $($body)* };
}

#[cfg(all(target_vendor = "apple", not(feature = "jvm")))]
#[macro_export]
macro_rules! on_android {
    ($($body:tt)*) => {};
}
