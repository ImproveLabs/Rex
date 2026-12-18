//! Rust closures that Swift calls: the closure parameters of `@Rexc` members.
//!
//! A generated method takes `&rexc::Closure<(A, B), R>` (or `&rexc::AsyncClosure`) for a Swift parameter of type
//! `(A, B) throws -> R` (or `async throws`). Swift calls the closure inline, on the thread that runs the member,
//! as often as it likes and for as long as it keeps it. Dropping the `Closure` revokes it: Swift's later calls get
//! the error `ERR_REXC_CLOSURE_DROPPED` and the closure is never called again, while the memory stays valid until
//! Swift lets go. A panic in the closure becomes the error `ERR_REXC_PANIC`.
use super::{CompleteFn, RexcBuf, REXC_DECODE_ERROR, REXC_ERROR, REXC_OK};
use crate::closure::{AsyncCallable, BoxFuture, Callable};
use crate::codec::{Encode, Reader, Writer};
use crate::{Args, Error, ErrorKind, Result};
use std::ffi::c_void;
use std::future::Future;
use std::marker::PhantomData;
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::pin::Pin;
use std::sync::{Arc, Mutex, OnceLock};
use std::task::{Context, Poll};

/// The status of a call to a closure that its Rust owner dropped.
pub const REXC_DROPPED: i32 = 4;

type CallFn = extern "C" fn(*mut c_void, *const u8, usize, *mut RexcBuf) -> i32;
type AsyncFn = extern "C" fn(*mut c_void, *const u8, usize, *mut c_void, CompleteFn);
type DropFn = extern "C" fn(*mut c_void);
type SlotsFn = extern "C" fn(*mut c_void, *const i64, *mut i64, *mut RexcBuf) -> i32;

extern "C" {
    fn malloc(size: usize) -> *mut c_void;
}

type SyncBody<A, R> = Arc<dyn Fn(A) -> Result<R> + Send + Sync>;
type AsyncBody<A, R> = Arc<dyn Fn(A) -> BoxFuture<R> + Send + Sync>;

/// What Swift holds: the closure until its owner drops it.
struct Slot<F> {
    body: Mutex<Option<F>>,
}

impl<F: Clone> Slot<F> {
    fn current(&self) -> Option<F> {
        self.body.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).clone()
    }
}

/// A sync Rust closure for a closure parameter `(A...) throws -> R` of a Swift member.
pub struct Closure<A, R> {
    slot: Arc<Slot<SyncBody<A, R>>>,
    _types: PhantomData<fn(A) -> R>,
}

impl<A: Args, R: Encode + 'static> Closure<A, R> {
    /// A closure from a Rust function of the closure's arguments that can't fail.
    pub fn new<F: Callable<A, R>>(function: F) -> Self {
        Self::from_body(Arc::new(move |args| Ok(function.call_with(args))))
    }

    /// A closure from a Rust function that can fail: its error is what the Swift closure throws.
    pub fn try_new<F: Callable<A, Result<R>>>(function: F) -> Self {
        Self::from_body(Arc::new(move |args| function.call_with(args)))
    }

    /// Calls the closure from Rust, as the module would (a mock module calls the closures it is given so): its
    /// result, or `ERR_REXC_CLOSURE_DROPPED` once its owner dropped or revoked it.
    pub fn call(&self, arguments: A) -> Result<R> {
        call_slot(&self.slot, arguments)
    }

    fn from_body(body: SyncBody<A, R>) -> Self {
        Closure { slot: Arc::new(Slot { body: Mutex::new(Some(body)) }), _types: PhantomData }
    }
}

impl<A, R> Closure<A, R> {
    /// A reference to the closure as the module holds one: what a mock keeps to call the closure later, from any
    /// thread, after the member that received it returned. See [`HeldClosure`].
    pub fn hold(&self) -> HeldClosure<A, R> {
        HeldClosure { slot: self.slot.clone() }
    }

    /// Revokes the closure now, as dropping it does.
    pub fn revoke(&self) {
        self.slot.body.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).take();
    }

    /// Leaves the closure to whoever holds it (Swift, from an earlier call; nothing in a mock): it stays callable
    /// until they let go of it, as Android's `detach` leaves it to Kotlin. Code that hands a module a closure for
    /// good reads the same on every backend.
    pub fn detach(self) {
        let this = std::mem::ManuallyDrop::new(self);
        // Rust's reference only, not revoked: Swift's references keep the body.
        drop(unsafe { std::ptr::read(&this.slot) });
    }
}

impl<A, R> Drop for Closure<A, R> {
    fn drop(&mut self) {
        // Swift may keep calling; the slot stays (it holds an Arc) and answers "dropped".
        self.slot.body.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).take();
    }
}

fn closure_dropped() -> Error {
    Error::with_kind(ErrorKind::ClosureDropped, "ERR_REXC_CLOSURE_DROPPED", "the Rust closure was dropped by its owner")
}

/// Calls the body outside the slot's lock, so the closure may install, revoke or call closures itself.
fn call_slot<A, R>(slot: &Slot<SyncBody<A, R>>, arguments: A) -> Result<R> {
    match slot.current() {
        Some(body) => body(arguments),
        None => Err(closure_dropped()),
    }
}

/// What a module holds of a [`Closure`] it received, as a value a test can keep: [`Closure::hold`] makes one, and a
/// mock stores it to call the closure later, on any thread, as Swift or Kotlin would after the member returned.
///
/// It sees what the module sees. While the owner keeps the `Closure`, [`HeldClosure::call`] runs it. Once the owner
/// drops or revokes it, a call fails with `ERR_REXC_CLOSURE_DROPPED`. After [`Closure::detach`] the closure stays
/// callable until the last holder lets go: dropping every `HeldClosure` (and every reference a module holds) drops the
/// Rust function, as the platform letting go of it does. Clone it freely; each clone is one more holder.
pub struct HeldClosure<A, R> {
    slot: Arc<Slot<SyncBody<A, R>>>,
}

impl<A, R> HeldClosure<A, R> {
    /// Calls the closure with its arguments as a tuple, on this thread: its result, or `ERR_REXC_CLOSURE_DROPPED` once
    /// its owner dropped or revoked it.
    pub fn call(&self, arguments: A) -> Result<R> {
        call_slot(&self.slot, arguments)
    }

    /// Whether the owner dropped or revoked the closure, so every call fails.
    pub fn is_revoked(&self) -> bool {
        self.slot.current().is_none()
    }
}

impl<A, R> Clone for HeldClosure<A, R> {
    fn clone(&self) -> Self {
        HeldClosure { slot: self.slot.clone() }
    }
}

/// Each encoding hands Swift one reference to the closure, which Swift releases when it lets go of the closure. If
/// Swift never decodes it (its arguments failed to decode before it, which bind-time signature checks rule out),
/// that reference leaks: the closure's memory, not a crash.
impl<A: Args, R: Encode + 'static> Encode for Closure<A, R> {
    fn encode(&self, writer: &mut Writer) {
        let context = Arc::into_raw(self.slot.clone()) as *mut c_void;
        (context as usize as u64).encode(writer);
        (call_sync::<A, R> as CallFn as usize as u64).encode(writer);
        (release::<SyncBody<A, R>> as DropFn as usize as u64).encode(writer);
        (call_slots::<A, R> as SlotsFn as usize as u64).encode(writer);
    }
}

extern "C" fn release<F>(context: *mut c_void) {
    drop(unsafe { Arc::from_raw(context as *const Slot<F>) });
}

/// Writes bytes into `out` with malloc, which Swift frees.
fn write_out(out: *mut RexcBuf, bytes: &[u8]) {
    let ptr = if bytes.is_empty() {
        std::ptr::null_mut()
    } else {
        let ptr = unsafe { malloc(bytes.len()) } as *mut u8;
        unsafe { std::ptr::copy_nonoverlapping(bytes.as_ptr(), ptr, bytes.len()) };
        ptr
    };
    unsafe { std::ptr::write(out, RexcBuf { ptr, len: bytes.len(), cap: bytes.len() }) };
}

fn error_bytes(code: &str, message: &str) -> Vec<u8> {
    let mut writer = Writer::new();
    code.encode(&mut writer);
    message.encode(&mut writer);
    writer.into_bytes()
}

/// The status and bytes of a finished closure call.
fn outcome<R: Encode>(result: std::thread::Result<Result<R>>) -> (i32, Vec<u8>) {
    match result {
        Ok(Ok(value)) => {
            let mut writer = Writer::new();
            value.encode(&mut writer);
            (REXC_OK, writer.into_bytes())
        }
        Ok(Err(error)) => (REXC_ERROR, error_bytes(&error.code, &error.message)),
        Err(payload) => (REXC_ERROR, error_bytes("ERR_REXC_PANIC", &crate::panic_message(&*payload))),
    }
}

fn dropped() -> (i32, Vec<u8>) {
    (REXC_DROPPED, error_bytes("ERR_REXC_CLOSURE_DROPPED", "the Rust closure was dropped by its owner"))
}

fn decode_failed(error: Error) -> (i32, Vec<u8>) {
    (REXC_DECODE_ERROR, error_bytes(&error.code, &error.message))
}

extern "C" fn call_sync<A: Args, R: Encode>(
    context: *mut c_void,
    args: *const u8,
    len: usize,
    out: *mut RexcBuf,
) -> i32 {
    let slot = unsafe { &*(context as *const Slot<SyncBody<A, R>>) };
    let (status, bytes) = match slot.current() {
        None => dropped(),
        Some(body) => {
            let input = if args.is_null() { &[][..] } else { unsafe { std::slice::from_raw_parts(args, len) } };
            match A::decode_args(&mut Reader::new(input)) {
                Err(error) => decode_failed(error),
                Ok(arguments) => outcome(catch_unwind(AssertUnwindSafe(|| body(arguments)))),
            }
        }
    };
    write_out(out, &bytes);
    status
}

/// The same closure called with primitives (rexc_apple.h, `rexc_closure_slots_fn`): Swift's `callSlots`, for a closure of
/// `Bool`, `Int32`, `Int`, `Int64`, `Float` and `Double` only. Nothing is encoded or allocated unless it fails.
extern "C" fn call_slots<A: Args, R: Encode>(
    context: *mut c_void,
    slots: *const i64,
    result: *mut i64,
    error: *mut RexcBuf,
) -> i32 {
    let slot = unsafe { &*(context as *const Slot<SyncBody<A, R>>) };
    let slots = unsafe { &*(slots as *const [i64; crate::MAX_CLOSURE_ARGUMENTS]) };
    let (status, bytes) = match slot.current() {
        None => dropped(),
        Some(body) => match A::from_slots(slots) {
            None => not_primitive(),
            Some(arguments) => match catch_unwind(AssertUnwindSafe(|| body(arguments))) {
                Ok(Ok(value)) => match value.to_slot() {
                    Some(value) => {
                        unsafe { std::ptr::write(result, value) };
                        return REXC_OK;
                    }
                    None => not_primitive(),
                },
                Ok(Err(failure)) => (REXC_ERROR, error_bytes(&failure.code, &failure.message)),
                Err(payload) => (REXC_ERROR, error_bytes("ERR_REXC_PANIC", &crate::panic_message(&*payload))),
            },
        },
    };
    write_out(error, &bytes);
    status
}

/// Swift called the slot function of a closure whose types are not all primitives: a Rexc bug, never an author's.
fn not_primitive() -> (i32, Vec<u8>) {
    (REXC_DECODE_ERROR, error_bytes("ERR_REXC_DECODE", "a closure of other than primitives was called with slots"))
}

// MARK: - Async closures

/// An async Rust closure for a closure parameter `(A...) async throws -> R` of a Swift member. Rust runs the future
/// with the spawner (`set_spawner`); the Swift call resumes when it completes. Cancelling the Swift task doesn't
/// cancel the future. (On Android the future is polled inline and then wherever it is woken, with no executor; see
/// PLAN.md.)
pub struct AsyncClosure<A, R> {
    slot: Arc<Slot<AsyncBody<A, R>>>,
    _types: PhantomData<fn(A) -> R>,
}

impl<A: Args, R: Encode + Send + 'static> AsyncClosure<A, R> {
    /// An async closure from a Rust async function of the closure's arguments.
    pub fn new<F: AsyncCallable<A, R>>(function: F) -> Self {
        let body: AsyncBody<A, R> = Arc::new(move |arguments| function.start_with(arguments));
        AsyncClosure { slot: Arc::new(Slot { body: Mutex::new(Some(body)) }), _types: PhantomData }
    }

    pub fn revoke(&self) {
        self.slot.body.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).take();
    }

    /// Leaves the closure to whoever holds it, unrevoked, as [`Closure::detach`] does.
    pub fn detach(self) {
        let this = std::mem::ManuallyDrop::new(self);
        drop(unsafe { std::ptr::read(&this.slot) });
    }

    /// Calls the closure from Rust, as the module would: its future, or `ERR_REXC_CLOSURE_DROPPED` once its owner
    /// dropped or revoked it.
    pub fn call(&self, arguments: A) -> BoxFuture<R> {
        start_slot(&self.slot, arguments)
    }
}

impl<A, R> AsyncClosure<A, R> {
    /// A reference to the closure as the module holds one, as [`Closure::hold`]: see [`HeldAsyncClosure`].
    pub fn hold(&self) -> HeldAsyncClosure<A, R> {
        HeldAsyncClosure { slot: self.slot.clone() }
    }
}

impl<A, R> Drop for AsyncClosure<A, R> {
    fn drop(&mut self) {
        self.slot.body.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).take();
    }
}

fn start_slot<A, R: Send + 'static>(slot: &Slot<AsyncBody<A, R>>, arguments: A) -> BoxFuture<R> {
    match slot.current() {
        Some(body) => body(arguments),
        None => Box::pin(std::future::ready(Err(closure_dropped()))),
    }
}

/// What a module holds of an [`AsyncClosure`], as [`HeldClosure`] is for a [`Closure`]: [`AsyncClosure::hold`] makes
/// one, with the same lifetime rules.
pub struct HeldAsyncClosure<A, R> {
    slot: Arc<Slot<AsyncBody<A, R>>>,
}

impl<A, R: Send + 'static> HeldAsyncClosure<A, R> {
    /// Starts the closure with its arguments as a tuple: its future, or `ERR_REXC_CLOSURE_DROPPED` once its owner
    /// dropped or revoked it.
    pub fn call(&self, arguments: A) -> BoxFuture<R> {
        start_slot(&self.slot, arguments)
    }

    /// Whether the owner dropped or revoked the closure, so every call fails.
    pub fn is_revoked(&self) -> bool {
        self.slot.current().is_none()
    }
}

impl<A, R> Clone for HeldAsyncClosure<A, R> {
    fn clone(&self) -> Self {
        HeldAsyncClosure { slot: self.slot.clone() }
    }
}

impl<A: Args, R: Encode + Send + 'static> Encode for AsyncClosure<A, R> {
    fn encode(&self, writer: &mut Writer) {
        let context = Arc::into_raw(self.slot.clone()) as *mut c_void;
        (context as usize as u64).encode(writer);
        (call_async::<A, R> as AsyncFn as usize as u64).encode(writer);
        (release::<AsyncBody<A, R>> as DropFn as usize as u64).encode(writer);
        // No slot function: Swift calls an async closure with encoded arguments.
        0u64.encode(writer);
    }
}

struct Completion {
    context: usize,
    complete: CompleteFn,
}

impl Completion {
    fn finish(self, status: i32, bytes: &[u8]) {
        (self.complete)(self.context as *mut c_void, status, bytes.as_ptr(), bytes.len());
    }
}

extern "C" fn call_async<A: Args, R: Encode + Send + 'static>(
    context: *mut c_void,
    args: *const u8,
    len: usize,
    complete_context: *mut c_void,
    complete: CompleteFn,
) {
    let slot = unsafe { &*(context as *const Slot<AsyncBody<A, R>>) };
    let completion = Completion { context: complete_context as usize, complete };
    let Some(body) = slot.current() else {
        let (status, bytes) = dropped();
        return completion.finish(status, &bytes);
    };
    let input = if args.is_null() { &[][..] } else { unsafe { std::slice::from_raw_parts(args, len) } };
    let arguments = match A::decode_args(&mut Reader::new(input)) {
        Ok(arguments) => arguments,
        Err(error) => {
            let (status, bytes) = decode_failed(error);
            return completion.finish(status, &bytes);
        }
    };
    // Creating the future runs the closure up to its first await: a panic there is reported too.
    let future = match catch_unwind(AssertUnwindSafe(|| body(arguments))) {
        Ok(future) => future,
        Err(payload) => {
            let (status, bytes) = outcome::<R>(Err(payload));
            return completion.finish(status, &bytes);
        }
    };
    spawn(Box::pin(async move {
        let (status, bytes) = outcome(CatchUnwind(future).await);
        completion.finish(status, &bytes);
    }));
}

/// Polls a future, turning a panic into the error of `outcome`.
struct CatchUnwind<O>(Pin<Box<dyn Future<Output = O> + Send>>);

impl<O> Future for CatchUnwind<O> {
    type Output = std::thread::Result<O>;

    fn poll(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<Self::Output> {
        match catch_unwind(AssertUnwindSafe(|| self.0.as_mut().poll(cx))) {
            Ok(Poll::Pending) => Poll::Pending,
            Ok(Poll::Ready(value)) => Poll::Ready(Ok(value)),
            Err(payload) => Poll::Ready(Err(payload)),
        }
    }
}

/// A task that runs an async closure's future to completion.
pub type Task = Pin<Box<dyn Future<Output = ()> + Send>>;

static SPAWNER: OnceLock<fn(Task)> = OnceLock::new();

/// Sets how the futures of async closures run, once, before the first one is called (for example on the app's tokio
/// runtime). By default each runs on its own thread with `block_on`.
pub fn set_spawner(spawner: fn(Task)) -> std::result::Result<(), fn(Task)> {
    SPAWNER.set(spawner)
}

fn spawn(task: Task) {
    match SPAWNER.get() {
        Some(spawner) => spawner(task),
        None => {
            std::thread::spawn(move || crate::block_on(task));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_detached_closure_stays_callable_for_its_holder_and_a_dropped_one_does_not() {
        let detached = Closure::new(|x: i32| x + 1);
        // What Swift holds after a call took the closure (`Encode` hands it the same reference).
        let held = detached.slot.clone();
        detached.detach();
        assert_eq!(held.current().map(|body| body((1,)).unwrap()), Some(2));

        let dropped = Closure::new(|x: i32| x + 1);
        let held = dropped.slot.clone();
        drop(dropped);
        assert!(held.current().is_none());

        let later = AsyncClosure::new(|x: i32| async move { Ok(x * 2) });
        let held = later.slot.clone();
        later.detach();
        let body = held.current().expect("the detached async closure was revoked");
        assert_eq!(crate::block_on(body((4,))).unwrap(), 8);
    }
}
