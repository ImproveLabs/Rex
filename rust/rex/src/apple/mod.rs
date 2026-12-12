//! The Apple backend: the generated Rust API of Swift `@RexModule` classes calls these.
//!
//! Each Swift module exports one C symbol, `rex_apple_<Class>_vtable`, returning a [`VTable`]: one C function pointer
//! per `@Rex` member, in declaration order, and the module's signature string. The generated code binds the vtable
//! once ([`Module::bind`]), which compares the signature with the one the code was generated from and names the first
//! member that differs, so a stale binding fails at startup instead of calling a function with the wrong arguments.
//!
//! Values cross in Expo's binary format ([`crate::codec`]), except for members whose arguments and result are all
//! scalars (the `direct` ABI), which the generated code calls with C values.

pub mod buffer;
mod closures;
mod shared_ref;
pub use buffer::RexBuffer;
pub use closures::{set_spawner, AsyncClosure, Closure, HeldAsyncClosure, HeldClosure, Task, REX_DROPPED};
pub use shared_ref::{lend, SharedRef, SharedRefArg};

use crate::codec::{decode_all, Decode, Reader, Writer};
use crate::{Error, ErrorKind, Result};
use std::ffi::{c_char, c_void, CStr};
use std::future::Future;
use std::marker::PhantomData;
use std::pin::Pin;
use std::sync::{Arc, Mutex};
use std::task::{Context, Poll, Waker};

// MARK: - C ABI

extern "C" {
    fn free(ptr: *mut c_void);
}

/// `rex_buf` of `rex_apple.h`: bytes allocated with malloc (by Swift, or by Rust for a closure's result), which
/// dropping frees with libc `free`, as `rex_apple_buf_free` does: no Swift runtime, so a mock build frees them too.
#[repr(C)]
pub struct RexBuf {
    pub ptr: *mut u8,
    pub len: usize,
    pub cap: usize,
}

impl RexBuf {
    pub const fn empty() -> Self {
        RexBuf { ptr: std::ptr::null_mut(), len: 0, cap: 0 }
    }

    pub fn as_slice(&self) -> &[u8] {
        if self.ptr.is_null() {
            &[]
        } else {
            unsafe { std::slice::from_raw_parts(self.ptr, self.len) }
        }
    }
}

impl Drop for RexBuf {
    #[inline]
    fn drop(&mut self) {
        if !self.ptr.is_null() {
            unsafe { free(self.ptr as *mut c_void) };
        }
    }
}

/// `rex_vtable` of `rex_apple.h` (REX.md, Appendix B).
#[repr(C)]
pub struct VTable {
    pub abi_version: u32,
    pub count: u32,
    /// Interim, for the Bun and Node host; Rust reads the members.
    pub signature: *const c_char,
    pub instance: extern "C" fn() -> *const c_void,
    pub members: *const MemberEntry,
}

/// `rex_member` of `rex_apple.h`: one member of a module, as its Spec declares it.
#[repr(C)]
pub struct MemberEntry {
    pub name: *const c_char,
    pub fingerprint: u64,
    pub entry: *const c_void,
    pub kind: u32,
    pub abi: u32,
}

/// The vtable version this crate speaks.
pub const ABI_VERSION: u32 = 2;

/// What a member is (`rex_member.kind`).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u32)]
pub enum Kind {
    Function = 0,
    Getter = 1,
    Setter = 2,
    Event = 3,
}

/// How a member's thunk is called (`rex_member.abi`).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u32)]
pub enum Abi {
    /// Scalars as C values, and a last `rex_buf *error`.
    Direct = 0,
    /// Arguments and result encoded.
    Buffer = 1,
    Async = 2,
}

/// `rex_member.abi`'s flag for a member isolated to the main actor.
pub const MAIN_ACTOR: u32 = 0x100;

/// A bound member's thunk, which a call casts to its convention.
#[derive(Clone, Copy)]
pub struct Entry(*const c_void);

// A thunk is a function pointer, callable from any thread.
unsafe impl Send for Entry {}
unsafe impl Sync for Entry {}

impl Entry {
    #[inline]
    pub fn get(self) -> *const c_void {
        self.0
    }
}

pub const REX_OK: i32 = 0;
pub const REX_ERROR: i32 = 1;
pub const REX_CANCELLED: i32 = 2;
pub const REX_DECODE_ERROR: i32 = 3;

pub type BufferThunk = extern "C" fn(*const c_void, *const u8, usize, *mut RexBuf) -> i32;
pub type CompleteFn = extern "C" fn(*mut c_void, i32, *const u8, usize);
pub type AsyncThunk = extern "C" fn(*const c_void, *const u8, usize, *mut c_void, CompleteFn) -> *mut c_void;
type EventFn = extern "C" fn(*mut c_void, *const u8, usize);
type DropFn = extern "C" fn(*mut c_void);

#[cfg(not(feature = "mock"))]
extern "C" {
    fn rex_apple_task_cancel(handle: *mut c_void);
    fn rex_apple_task_release(handle: *mut c_void);
    fn rex_apple_event_subscribe(
        instance: *const c_void,
        name: *const u8,
        name_len: usize,
        context: *mut c_void,
        callback: EventFn,
        drop: DropFn,
    ) -> u64;
    fn rex_apple_event_unsubscribe(instance: *const c_void, token: u64);
}

/// With `mock`, nothing links RexCore: no call reaches Swift, so these never run, and the build references no Swift
/// symbol.
#[cfg(feature = "mock")]
#[allow(clippy::missing_safety_doc)]
mod no_swift {
    use super::{DropFn, EventFn};
    use std::ffi::c_void;

    const MOCKED: &str = "Rex: a mock build (the `mock` feature) reached the Swift runtime";

    pub unsafe fn rex_apple_task_cancel(_: *mut c_void) {
        unreachable!("{MOCKED}")
    }
    pub unsafe fn rex_apple_task_release(_: *mut c_void) {
        unreachable!("{MOCKED}")
    }
    pub unsafe fn rex_apple_event_subscribe(
        _: *const c_void,
        _: *const u8,
        _: usize,
        _: *mut c_void,
        _: EventFn,
        _: DropFn,
    ) -> u64 {
        unreachable!("{MOCKED}")
    }
    pub unsafe fn rex_apple_event_unsubscribe(_: *const c_void, _: u64) {
        unreachable!("{MOCKED}")
    }
}
#[cfg(feature = "mock")]
use no_swift::*;

/// The error a failed call wrote: its code and message, and the kind its status says.
fn error_from_status(status: i32, bytes: &[u8]) -> Error {
    let mut reader = Reader::new(bytes);
    let code = String::decode(&mut reader).unwrap_or_else(|_| "ERR_UNKNOWN".into());
    let message = String::decode(&mut reader).unwrap_or_default();
    let mut error = Error::new(code, message);
    match status {
        REX_CANCELLED => error.kind = ErrorKind::Cancelled,
        REX_DECODE_ERROR => error.kind = ErrorKind::Decode,
        _ => {}
    }
    error
}

// MARK: - Modules

/// A bound module: the instance that the Swift registry owns and its vtable.
pub struct Module {
    vtable: &'static VTable,
    instance: *const c_void,
    name: &'static str,
}

// The instance is a Swift class instance that the registry keeps for the process, and every `@Rex`
// member is callable from any thread.
unsafe impl Send for Module {}
unsafe impl Sync for Module {}

impl Module {
    /// Binds a module: checks its vtable's version, then asks the Rex registry for the instance (creating it if this is
    /// the first use). Each member is bound after, by name ([`Module::member`]).
    ///
    /// # Safety
    /// `vtable` must be what a `rex_apple_<Class>_vtable` symbol returned.
    pub unsafe fn bind(vtable: *const VTable, module: &'static str) -> Result<Module> {
        let vtable = &*vtable;
        if vtable.abi_version != ABI_VERSION {
            return Err(Error::drift(format!(
                "Rex module '{module}': vtable version {} (this crate speaks {ABI_VERSION}): rebuild the Swift side",
                vtable.abi_version
            )));
        }
        let instance = (vtable.instance)();
        Ok(Module { vtable, instance, name: module })
    }

    /// Binds one member: the one named `name` of `kind`, whose fingerprint must be that of `text`, the canonical text
    /// this Rust code was compiled from, and whose convention `abi`. Else `ERR_REX_NO_MEMBER` or `ERR_REX_DRIFT`,
    /// naming the member.
    pub fn member(&self, name: &str, kind: Kind, text: &str, abi: Option<(Abi, bool)>) -> Result<Entry> {
        let members = unsafe { std::slice::from_raw_parts(self.vtable.members, self.vtable.count as usize) };
        let found = members.iter().find(|m| unsafe { CStr::from_ptr(m.name) }.to_bytes() == name.as_bytes());
        let Some(found) = found.filter(|m| m.kind == kind as u32) else {
            return Err(Error::new(
                "ERR_REX_NO_MEMBER",
                format!("the Swift module '{}' has no {kind:?} '{name}': rebuild it from the declaration", self.name),
            ));
        };
        let expected = crate::wire::fingerprint(text);
        if found.fingerprint != expected {
            return Err(Error::drift(format!(
                "'{}.{name}' was declared differently when the Swift side was built (fingerprint {:016x}; this Rust 
                 code has {expected:016x}, of `{text}`): build both from one revision of the declaration",
                self.name, found.fingerprint
            )));
        }
        if let Some((abi, main_actor)) = abi {
            let wanted = abi as u32 | if main_actor { MAIN_ACTOR } else { 0 };
            if found.abi != wanted {
                return Err(Error::drift(format!(
                    "'{}.{name}': the Swift thunk's convention is {:#x}, this Rust code calls {wanted:#x}",
                    self.name, found.abi
                )));
            }
        }
        Ok(Entry(found.entry))
    }

    #[inline]
    pub fn instance(&self) -> *const c_void {
        self.instance
    }

    /// The result of a direct call: `Err` with what the thunk wrote into `error`, if it wrote anything.
    #[inline]
    pub fn direct<R>(value: R, error: RexBuf) -> Result<R> {
        if error.ptr.is_null() {
            Ok(value)
        } else {
            Err(error_from_status(REX_ERROR, error.as_slice()))
        }
    }

    /// Calls a buffer thunk with encoded arguments and decodes its result.
    #[inline]
    pub fn call<R: Decode>(&self, entry: Entry, arguments: &Writer) -> Result<R> {
        let thunk: BufferThunk = unsafe { std::mem::transmute(entry.get()) };
        let mut out = RexBuf::empty();
        let bytes = arguments.bytes();
        let status = thunk(self.instance, bytes.as_ptr(), bytes.len(), &mut out);
        if status != REX_OK {
            return Err(error_from_status(status, out.as_slice()));
        }
        decode_all(out.as_slice())
    }

    /// Calls a buffer thunk whose result is a platform object (`SharedRef<T>`), which Swift gives with a retain that
    /// the returned [`SharedRef`] adopts.
    pub fn call_shared_ref(&self, entry: Entry, arguments: &Writer) -> Result<SharedRef> {
        self.call::<shared_ref::Given>(entry, arguments).map(|given| given.0)
    }

    /// [`Module::call_shared_ref`] for an optional result (`SharedRef<T>?`).
    pub fn call_opt_shared_ref(&self, entry: Entry, arguments: &Writer) -> Result<Option<SharedRef>> {
        self.call::<shared_ref::GivenOptional>(entry, arguments).map(|given| given.0)
    }

    /// Starts an async member. The call starts now, like a JavaScript promise; dropping the future
    /// before it completes cancels the Swift task.
    pub fn call_async<R: Decode>(&self, entry: Entry, arguments: &Writer) -> AsyncCall<R> {
        self.start_async(entry, arguments, decode_all::<R>)
    }

    /// [`Module::call_async`] for a member whose result is a platform object (`SharedRef<T>`), which Swift gives with
    /// a retain that the result adopts.
    pub fn call_async_shared_ref(&self, entry: Entry, arguments: &Writer) -> AsyncCall<SharedRef> {
        self.start_async(entry, arguments, |bytes| decode_all::<shared_ref::Given>(bytes).map(|given| given.0))
    }

    /// [`Module::call_async_shared_ref`] for an optional result (`SharedRef<T>?`).
    pub fn call_async_opt_shared_ref(&self, entry: Entry, arguments: &Writer) -> AsyncCall<Option<SharedRef>> {
        self.start_async(entry, arguments, |bytes| decode_all::<shared_ref::GivenOptional>(bytes).map(|given| given.0))
    }

    fn start_async<R>(&self, entry: Entry, arguments: &Writer, decode: fn(&[u8]) -> Result<R>) -> AsyncCall<R> {
        let thunk: AsyncThunk = unsafe { std::mem::transmute(entry.get()) };
        let shared = Shared::new(decode);
        let context = Arc::into_raw(shared.clone()) as *mut c_void;
        let bytes = arguments.bytes();
        let handle = thunk(self.instance, bytes.as_ptr(), bytes.len(), context, complete::<R>);
        AsyncCall { shared, handle, local: None, end_task: Some(end_task), _result: PhantomData }
    }

    /// Calls a buffer thunk on the main queue and resolves with its result: the async form of a synchronous
    /// `@MainActor` member. It runs when the main thread next drains its queue (its run loop, or `dispatch_main`); the
    /// thunk then finds itself on the main thread. Dropping the future first doesn't stop the call.
    pub fn call_on_main<R: Decode>(&self, entry: Entry, arguments: &Writer) -> AsyncCall<R> {
        self.call_on_main_keeping(entry, arguments, Vec::new())
    }

    /// [`Module::call_on_main`] for arguments that lend platform objects ([`lend`]): `kept` holds a retain of each
    /// until the member has run, since the call outlives the caller's borrow.
    pub fn call_on_main_keeping<R: Decode>(
        &self,
        entry: Entry,
        arguments: &Writer,
        kept: Vec<Option<SharedRef>>,
    ) -> AsyncCall<R> {
        self.on_main(entry, arguments, kept, decode_all::<R>)
    }

    /// [`Module::call_on_main_keeping`] for a member whose result is a platform object (`SharedRef<T>`).
    pub fn call_on_main_shared_ref(
        &self,
        entry: Entry,
        arguments: &Writer,
        kept: Vec<Option<SharedRef>>,
    ) -> AsyncCall<SharedRef> {
        self.on_main(entry, arguments, kept, |bytes| decode_all::<shared_ref::Given>(bytes).map(|given| given.0))
    }

    /// [`Module::call_on_main_shared_ref`] for an optional result (`SharedRef<T>?`).
    pub fn call_on_main_opt_shared_ref(
        &self,
        entry: Entry,
        arguments: &Writer,
        kept: Vec<Option<SharedRef>>,
    ) -> AsyncCall<Option<SharedRef>> {
        self.on_main(entry, arguments, kept, |bytes| {
            decode_all::<shared_ref::GivenOptional>(bytes).map(|given| given.0)
        })
    }

    fn on_main<R>(
        &self,
        entry: Entry,
        arguments: &Writer,
        kept: Vec<Option<SharedRef>>,
        decode: fn(&[u8]) -> Result<R>,
    ) -> AsyncCall<R> {
        struct Job {
            complete: extern "C" fn(*mut c_void, i32, *const u8, usize),
            thunk: BufferThunk,
            instance: usize,
            arguments: Vec<u8>,
            context: *mut c_void,
            _kept: Vec<Option<SharedRef>>,
        }
        extern "C" fn run(job: *mut c_void) {
            let job = unsafe { Box::from_raw(job as *mut Job) };
            let mut out = RexBuf::empty();
            let status =
                (job.thunk)(job.instance as *const c_void, job.arguments.as_ptr(), job.arguments.len(), &mut out);
            let bytes = out.as_slice();
            (job.complete)(job.context, status, bytes.as_ptr(), bytes.len());
        }
        extern "C" {
            static _dispatch_main_q: c_void;
            fn dispatch_async_f(queue: *const c_void, context: *mut c_void, work: extern "C" fn(*mut c_void));
        }
        let shared = Shared::new(decode);
        let job = Box::new(Job {
            complete: complete::<R>,
            thunk: unsafe { std::mem::transmute::<*const c_void, BufferThunk>(entry.get()) },
            instance: self.instance as usize,
            arguments: arguments.bytes().to_vec(),
            context: Arc::into_raw(shared.clone()) as *mut c_void,
            _kept: kept,
        });
        unsafe { dispatch_async_f(&_dispatch_main_q, Box::into_raw(job) as *mut c_void, run) };
        AsyncCall { shared, handle: std::ptr::null_mut(), local: None, end_task: None, _result: PhantomData }
    }

    /// Adds a listener of a Swift `@Event`. It runs on the thread that sends the event, with the payload or the error
    /// of decoding it; dropping the subscription removes it, and no delivery starts after that.
    pub fn subscribe<P, F>(&self, event: &str, listener: F) -> Subscription
    where
        P: Decode,
        F: Fn(Result<P>) + Send + Sync + 'static,
    {
        let callback: Box<dyn Fn(&[u8]) + Send + Sync> = Box::new(move |bytes: &[u8]| listener(decode_all::<P>(bytes)));
        let context = Box::into_raw(Box::new(callback)) as *mut c_void;
        let token = unsafe {
            rex_apple_event_subscribe(self.instance, event.as_ptr(), event.len(), context, deliver, drop_listener)
        };
        // The removal is kept with the subscription, so only a build that subscribes to Swift references Swift's
        // symbol: a mock build of Kotlin modules on this backend links without RexCore.
        let instance = self.instance as usize;
        let remove = move || unsafe { rex_apple_event_unsubscribe(instance as *const c_void, token) };
        Subscription { on_drop: Some(Box::new(remove)) }
    }
}

extern "C" fn deliver(context: *mut c_void, ptr: *const u8, len: usize) {
    let callback = unsafe { &*(context as *const Box<dyn Fn(&[u8]) + Send + Sync>) };
    let bytes = if ptr.is_null() { &[][..] } else { unsafe { std::slice::from_raw_parts(ptr, len) } };
    // A panic must not unwind into Swift.
    if std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| callback(bytes))).is_err() {
        eprintln!("Rex: an event listener panicked");
    }
}

extern "C" fn drop_listener(context: *mut c_void) {
    drop(unsafe { Box::from_raw(context as *mut Box<dyn Fn(&[u8]) + Send + Sync>) });
}

/// A listener of a Swift `@Event`. Dropping it removes the listener.
pub struct Subscription {
    /// For a listener that Rust keeps (a mock's, [`Subscription::from_fn`]): what removes it.
    on_drop: Option<Box<dyn FnOnce() + Send + Sync>>,
}

impl Subscription {
    /// A subscription to a listener that Rust keeps, such as a mock module's: dropping it runs `remove`.
    pub fn from_fn(remove: impl FnOnce() + Send + Sync + 'static) -> Subscription {
        Subscription { on_drop: Some(Box::new(remove)) }
    }
}

unsafe impl Send for Subscription {}
unsafe impl Sync for Subscription {}

impl Drop for Subscription {
    fn drop(&mut self) {
        if let Some(remove) = self.on_drop.take() {
            remove();
        }
    }
}

// MARK: - Async calls

struct Shared<R> {
    state: Mutex<State<R>>,
    /// Reads the result's bytes: a platform object's or a buffer's reference is adopted then, inside the completion.
    decode: fn(&[u8]) -> Result<R>,
}

impl<R> Shared<R> {
    fn new(decode: fn(&[u8]) -> Result<R>) -> Arc<Self> {
        Arc::new(Shared { state: Mutex::new(State { result: None, waker: None }), decode })
    }
}

struct State<R> {
    result: Option<Result<R>>,
    waker: Option<Waker>,
}

/// Swift completed the call. The result is decoded here, so what it gives (a platform object's retain, a buffer's
/// reference) is adopted at once: a result nobody awaits is dropped like any value and leaks nothing.
extern "C" fn complete<R>(context: *mut c_void, status: i32, ptr: *const u8, len: usize) {
    let shared = unsafe { Arc::from_raw(context as *const Shared<R>) };
    let bytes: &[u8] = if ptr.is_null() { &[] } else { unsafe { std::slice::from_raw_parts(ptr, len) } };
    let result = if status == REX_OK { (shared.decode)(bytes) } else { Err(error_from_status(status, bytes)) };
    let waker = {
        let mut state = shared.state.lock().unwrap();
        state.result = Some(result);
        state.waker.take()
    };
    if let Some(waker) = waker {
        waker.wake();
    }
}

/// The future of an async Swift member. Dropping it before it completes cancels the Swift task.
pub struct AsyncCall<R> {
    shared: Arc<Shared<R>>,
    /// The Swift task, or null when the arguments didn't decode and nothing started.
    handle: *mut c_void,
    /// A call that Rust answers (a mock's): its future, polled in place of the Swift task's result.
    local: Option<crate::BoxFuture<R>>,
    /// Ends the Swift task (`call_async`'s): kept with the call, so only a build that calls Swift references Swift's
    /// symbols.
    end_task: Option<fn(*mut c_void, bool)>,
    _result: PhantomData<fn() -> R>,
}

impl<R: Send + 'static> AsyncCall<R> {
    /// A call that Rust answers with `future`, such as a mock module's.
    pub fn from_future(future: impl Future<Output = Result<R>> + Send + 'static) -> AsyncCall<R> {
        let shared = Shared::new(|_| Err(Error::new("ERR_REX_UNREACHABLE", "a call Rust answers has no Swift result")));
        AsyncCall {
            shared,
            handle: std::ptr::null_mut(),
            local: Some(Box::pin(future)),
            end_task: None,
            _result: PhantomData,
        }
    }

    /// A call that has already finished with `result`.
    pub fn ready(result: Result<R>) -> AsyncCall<R> {
        Self::from_future(std::future::ready(result))
    }
}

unsafe impl<R: Send> Send for AsyncCall<R> {}

impl<R: Decode> Future for AsyncCall<R> {
    type Output = Result<R>;

    fn poll(self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<Self::Output> {
        let this = self.get_mut();
        if let Some(local) = this.local.as_mut() {
            return local.as_mut().poll(cx);
        }
        let mut state = this.shared.state.lock().unwrap();
        match state.result.take() {
            Some(result) => Poll::Ready(result),
            None => {
                state.waker = Some(cx.waker().clone());
                Poll::Pending
            }
        }
    }
}

impl<R> AsyncCall<R> {
    /// True once Swift has completed the call.
    pub fn is_complete(&self) -> bool {
        self.shared.state.lock().unwrap().result.is_some()
    }
}

impl<R> Drop for AsyncCall<R> {
    fn drop(&mut self) {
        let Some(end_task) = self.end_task else { return };
        if self.handle.is_null() {
            return;
        }
        let finished = self.shared.state.lock().unwrap().result.is_some();
        end_task(self.handle, finished);
    }
}

/// Cancels a Swift task unless it `finished`, then releases it.
fn end_task(handle: *mut c_void, finished: bool) {
    unsafe {
        if !finished {
            rex_apple_task_cancel(handle);
        }
        rex_apple_task_release(handle);
    }
}
