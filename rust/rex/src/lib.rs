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
mod closure;
pub mod codec;
pub mod wire;

pub use activity::{on_activity, ActivityChange, ActivityId};
pub use closure::{Args, AsyncCallable, BoxFuture, Callable, MAX_CLOSURE_ARGUMENTS};
pub use codec::{decode_all, Date, Decode, Encode, Reader, Url, Writer};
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

/// What a generated `Module::get()` and `try_get()` return, with one shape on every backend, mocks included: a handle
/// that dereferences to the module, so `Adder::get().add(1, 2)` and `describe(&adder)` (for a `fn describe(adder:
/// &Adder)`) read the same, and lint-clean, everywhere.
///
/// Underneath, on Apple it is the module bound once for the process (a `&'static` reference, which costs nothing to
/// clone); on Android it is the module bound to the current host, which a host change replaces (an `Arc`: holding it
/// keeps calling the host it was bound to).
pub struct Bound<T: 'static> {
    #[cfg(all(target_vendor = "apple", not(feature = "jvm")))]
    inner: &'static T,
    #[cfg(not(all(target_vendor = "apple", not(feature = "jvm"))))]
    inner: std::sync::Arc<T>,
}

#[cfg(all(target_vendor = "apple", not(feature = "jvm")))]
impl<T: 'static> From<&'static T> for Bound<T> {
    fn from(inner: &'static T) -> Self {
        Bound { inner }
    }
}

#[cfg(not(all(target_vendor = "apple", not(feature = "jvm"))))]
impl<T: 'static> From<std::sync::Arc<T>> for Bound<T> {
    fn from(inner: std::sync::Arc<T>) -> Self {
        Bound { inner }
    }
}

impl<T: 'static> std::ops::Deref for Bound<T> {
    type Target = T;

    fn deref(&self) -> &T {
        &self.inner
    }
}

impl<T: 'static> AsRef<T> for Bound<T> {
    fn as_ref(&self) -> &T {
        &self.inner
    }
}

impl<T: 'static> std::borrow::Borrow<T> for Bound<T> {
    fn borrow(&self) -> &T {
        &self.inner
    }
}

impl<T: 'static> Clone for Bound<T> {
    #[cfg(all(target_vendor = "apple", not(feature = "jvm")))]
    fn clone(&self) -> Self {
        Bound { inner: self.inner }
    }

    #[cfg(not(all(target_vendor = "apple", not(feature = "jvm"))))]
    fn clone(&self) -> Self {
        Bound { inner: std::sync::Arc::clone(&self.inner) }
    }
}

impl<T: std::fmt::Debug + 'static> std::fmt::Debug for Bound<T> {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        std::fmt::Debug::fmt(&**self, f)
    }
}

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

/// The backend this build calls: `"apple"` or `"android"`.
pub const BACKEND: &str = if cfg!(all(target_vendor = "apple", not(feature = "jvm"))) { "apple" } else { "android" };

// MARK: - Errors

/// A failure of a call: the code that JavaScript would see on the same error (a Swift `CodedError`'s or a Kotlin
/// `CodedException`'s code, else the error's type name) and its message, or one of Rex's own codes
/// (`ERR_REX_DRIFT`, `ERR_REX_DECODE`, ...), which [`Error::kind`] names.
#[derive(Clone, PartialEq, Eq)]
pub struct Error {
    pub kind: ErrorKind,
    pub code: String,
    pub message: String,
}

/// What kind of failure an [`Error`] is. A module's own errors are `Thrown`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum ErrorKind {
    /// The module threw (or a Rust closure returned an error).
    Thrown,
    /// `ERR_REX_CANCELLED` (Kotlin also `ERR_CANCELED`): the call was cancelled.
    Cancelled,
    /// `ERR_REX_DECODE`: a value didn't decode, so the bindings and the module disagree about it.
    Decode,
    /// `ERR_REX_DRIFT` (and `ERR_REX_NO_MEMBER`): the module is not the one the bindings were generated from;
    /// regenerate them.
    Drift,
    /// `ERR_REX_CLOSURE_DROPPED`: the module called a closure whose Rust owner dropped it.
    ClosureDropped,
    /// `ERR_REX_PANIC`: a Rust closure panicked.
    Panic,
    /// `ERR_ACTIVITY_GONE` (Android only): the [`ActivityId`] named an activity that has been destroyed.
    ActivityGone,
}

impl Error {
    /// An error with a code; its kind follows from the code.
    pub fn new(code: impl Into<String>, message: impl Into<String>) -> Error {
        let code = code.into();
        Error { kind: kind_of(&code), code, message: message.into() }
    }

    pub fn with_kind(kind: ErrorKind, code: impl Into<String>, message: impl Into<String>) -> Error {
        Error { kind, code: code.into(), message: message.into() }
    }

    /// What an [`AsyncClosure`]'s future returns to give up: the module's call waiting on it is cancelled.
    pub fn cancelled(message: impl Into<String>) -> Error {
        Error::with_kind(ErrorKind::Cancelled, "ERR_REX_CANCELLED", message)
    }

    pub fn kind(&self) -> ErrorKind {
        self.kind
    }

    pub(crate) fn decode(message: impl Into<String>) -> Error {
        Error::with_kind(ErrorKind::Decode, "ERR_REX_DECODE", message)
    }

    #[allow(dead_code)]
    pub(crate) fn drift(message: impl Into<String>) -> Error {
        Error::with_kind(ErrorKind::Drift, "ERR_REX_DRIFT", message)
    }
}

fn kind_of(code: &str) -> ErrorKind {
    match code {
        "ERR_REX_CANCELLED" | "ERR_CANCELED" | "ERR_CANCELLED" => ErrorKind::Cancelled,
        "ERR_REX_DECODE" => ErrorKind::Decode,
        "ERR_REX_DRIFT" | "ERR_REX_NO_MEMBER" => ErrorKind::Drift,
        "ERR_REX_CLOSURE_DROPPED" => ErrorKind::ClosureDropped,
        "ERR_REX_PANIC" => ErrorKind::Panic,
        "ERR_ACTIVITY_GONE" => ErrorKind::ActivityGone,
        _ => ErrorKind::Thrown,
    }
}

impl std::fmt::Debug for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{}: {}", self.code, self.message)
    }
}

impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{}: {}", self.code, self.message)
    }
}

impl std::error::Error for Error {}

/// A view that failed (`ERR_REX_BUFFER_CLOSED`, `ERR_REX_LAYOUT_DRIFT`, ...) as a member's error, so code that returns
/// `rex::Result`, a mock's member among it, makes a view with `?`.
impl From<rex_buffer::Error> for Error {
    fn from(error: rex_buffer::Error) -> Error {
        Error::new(error.code, error.message)
    }
}

pub type Result<T> = std::result::Result<T, Error>;

pub(crate) fn panic_message(payload: &(dyn std::any::Any + Send)) -> String {
    payload
        .downcast_ref::<&str>()
        .map(|s| s.to_string())
        .or_else(|| payload.downcast_ref::<String>().cloned())
        .unwrap_or_else(|| "a Rust closure panicked".into())
}

/// Polls a future exactly once, with a waker that does nothing: how a test drops an in-flight call.
pub fn poll_once<F: std::future::Future + Unpin>(future: &mut F) -> std::task::Poll<F::Output> {
    struct Noop;
    impl std::task::Wake for Noop {
        fn wake(self: std::sync::Arc<Self>) {}
    }
    let waker = std::task::Waker::from(std::sync::Arc::new(Noop));
    std::pin::Pin::new(future).poll(&mut std::task::Context::from_waker(&waker))
}

/// Runs a future to completion on the calling thread, parking between polls: enough for tests and for callers
/// without an async runtime.
pub fn block_on<F: std::future::Future>(future: F) -> F::Output {
    struct ThreadWaker(std::thread::Thread);
    impl std::task::Wake for ThreadWaker {
        fn wake(self: std::sync::Arc<Self>) {
            self.0.unpark();
        }
    }
    let waker = std::task::Waker::from(std::sync::Arc::new(ThreadWaker(std::thread::current())));
    let mut cx = std::task::Context::from_waker(&waker);
    let mut future = std::pin::pin!(future);
    loop {
        if let std::task::Poll::Ready(value) = future.as_mut().poll(&mut cx) {
            return value;
        }
        std::thread::park();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_kind_follows_the_code() {
        assert_eq!(Error::new("ERR_REX_DRIFT", "x").kind(), ErrorKind::Drift);
        assert_eq!(Error::new("ERR_CANCELED", "x").kind(), ErrorKind::Cancelled);
        assert_eq!(Error::new("ERR_ACTIVITY_GONE", "x").kind(), ErrorKind::ActivityGone);
        assert_eq!(Error::new("ERR_CLIPBOARD_EMPTY", "x").kind(), ErrorKind::Thrown);
        assert_eq!(format!("{:?}", Error::new("E", "m")), "E: m");
    }
}
