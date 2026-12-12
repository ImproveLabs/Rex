//! The Android backend: typed calls into the Kotlin modules Rex created, through librex-core's C table.
//!
//! Generated bindings (one struct per module, one method per `@Rex` member) bind each member once with its
//! `shape#fingerprint` ([`Module::bind`]), then call it through a [`Call`]. Nothing here needs, loads or waits on
//! JavaScript. Rust gets the host from Kotlin as two numbers (`RexHost.apiPointer`, `RexHost.nativePointer`):
//! [`init`] keeps the first host for `Module::get()` and for closures and buffers made without one.

pub mod buffer;
pub mod closure;
mod shared_ref;
pub mod sys;

use std::cell::Cell;
use std::ffi::{c_char, c_void, CStr, CString};
use std::future::Future;
use std::marker::PhantomData;
use std::mem::MaybeUninit;
use std::pin::Pin;
use std::sync::{Arc, Mutex, OnceLock};
use std::task::{Context, Poll, Waker};

use crate::codec::{Decode, Encode, Reader, Writer};
use crate::{Error, Result};
pub use buffer::RexBuffer;
pub use closure::{pending_async_calls, AsyncClosure, Closure, ClosureArg, HeldAsyncClosure, HeldClosure};
pub use shared_ref::{SharedRef, SharedRefArg};
use sys::{rex_api, rex_bytes, rex_error, rex_function, rex_jvalue, rex_module, rex_result};

thread_local! {
    /// Synchronous calls finished on this thread, for telling a stale [`Outcome`] apart.
    static CALLS: Cell<u64> = const { Cell::new(0) };
}

impl Error {
    /// The error librex-core wrote, which this frees.
    pub(crate) unsafe fn take(api: &rex_api, error: *mut rex_error) -> Self {
        if error.is_null() {
            return Error::new("ERR_REX_UNKNOWN", "the call failed without an error");
        }
        let code = CStr::from_ptr((*error).code).to_string_lossy().into_owned();
        let message = CStr::from_ptr((*error).message).to_string_lossy().into_owned();
        (api.error_free)(error);
        Error::new(code, message)
    }
}

fn cstring(value: &str) -> CString {
    CString::new(value).expect("names never contain NUL")
}

/// The Rex host: the registry that created every module instance. Rust gets it from Kotlin as two
/// numbers (`RexHost.apiPointer`, `RexHost.nativePointer`), so this crate links nothing.
#[derive(Clone, Copy)]
pub struct Host {
    api: &'static rex_api,
    raw: *mut c_void,
}

unsafe impl Send for Host {}
unsafe impl Sync for Host {}

/// Whether a core table of `version` and `size` serves this crate: the same major version, and at least
/// every entry this crate knows (the versioning rule in rex_android.h).
pub fn check_abi(version: u32, size: u32) -> Result<()> {
    if version != sys::REX_ANDROID_ABI_VERSION {
        return Err(Error::new(
            "ERR_REX_ABI",
            format!(
                "librex-core speaks Rex ABI {version}, this crate {}: build both from the same Rex version",
                sys::REX_ANDROID_ABI_VERSION
            ),
        ));
    }
    let needed = std::mem::size_of::<rex_api>();
    if (size as usize) < needed {
        return Err(Error::new(
            "ERR_REX_ABI",
            format!("librex-core's table is {size} bytes, this crate calls entries up to {needed}: librex-core is older than this crate"),
        ));
    }
    Ok(())
}

/// librex-core's table, once found: from the first [`Host::from_raw`], or from the library itself ([`api`]).
static API: OnceLock<&'static rex_api> = OnceLock::new();

/// The calling thread's `JNIEnv*`, for JNI and NDK functions that take one (`ANativeWindow_fromSurface` with
/// [`SharedRef::as_raw`]). Asked of the VM each time, never remembered; a thread the VM does not know is attached
/// (as a daemon) first, as a Rex call would.
pub fn env() -> Result<*mut c_void> {
    let api = api()?;
    let env = unsafe { (api.current_env)() };
    if env.is_null() {
        return Err(Error::new("ERR_REX_NO_ENV", "this thread could not be attached to the Java VM"));
    }
    Ok(env)
}

/// librex-core's table, found without Kotlin's help: `rex_android_api`, an exported symbol of librex-core, which
/// the Kotlin runtime has loaded by the time a host exists. For Rust that is loaded by the app's own native library
/// (its `JNI_OnLoad`, or any function it calls) and was never handed `RexHost.apiPointer` by an `external fun`.
pub fn api() -> Result<&'static rex_api> {
    if let Some(api) = API.get() {
        return Ok(api);
    }
    let found = unsafe { find_api() }.ok_or_else(|| {
        Error::new(
            "ERR_REX_NO_HOST",
            "librex-core is not loaded in this process: start a RexHost (Kotlin) before calling Rex from Rust",
        )
    })?;
    check_abi(found.abi_version, found.size)?;
    Ok(API.get_or_init(|| found))
}

/// librex-core's table as the loaded library exports it (`rex_android_api`), or `None` when librex-core is not loaded.
/// [`api`] uses it when no `Host::from_raw` came first.
pub fn library_api() -> Option<&'static rex_api> {
    unsafe { find_api() }
}

unsafe fn find_api() -> Option<&'static rex_api> {
    extern "C" {
        fn dlopen(path: *const std::ffi::c_char, flags: i32) -> *mut c_void;
        fn dlsym(handle: *mut c_void, symbol: *const std::ffi::c_char) -> *mut c_void;
    }
    // RTLD_NOLOAD: only a library already loaded (by System.loadLibrary, in the app's namespace) is found.
    #[cfg(target_os = "android")]
    const FLAGS: i32 = 0x0002 | 0x0004; // RTLD_NOW | RTLD_NOLOAD
    #[cfg(not(target_os = "android"))]
    const FLAGS: i32 = 0x0002 | 0x0010; // RTLD_NOW | RTLD_NOLOAD (Darwin)
    let names: [&[u8]; 2] = [b"librex-core.so\0", b"librex-core.dylib\0"];
    for name in names {
        let handle = dlopen(name.as_ptr().cast(), FLAGS);
        if !handle.is_null() {
            let symbol = dlsym(handle, b"rex_android_api\0".as_ptr().cast());
            if !symbol.is_null() {
                let function: unsafe extern "C" fn() -> *const rex_api = std::mem::transmute(symbol);
                return function().as_ref();
            }
        }
    }
    None
}

/// Installs the process's table from the two numbers Kotlin hands over (`RexHost.apiPointer`,
/// `RexHost.nativePointer`) and returns that host. Optional: [`host`] finds both without it.
///
/// # Safety
/// As for [`Host::from_raw`].
pub unsafe fn init(api: i64, host: i64) -> Result<Host> {
    Host::from_raw(api, host)
}

/// The process's current host: the `RexHost` started last and not yet closed, as librex-core reports it on every
/// call (so a host closed and started again is found again). This is what `Module::get()`, `Closure::new` and
/// `RexBuffer::allocate` use.
pub fn host() -> Result<Host> {
    let api = api()?;
    let raw = unsafe { (api.current_host)() };
    if raw.is_null() {
        return Err(Error::new(
            "ERR_REX_NO_HOST",
            "Rex has no host: no RexHost is started in this process (or it was closed)",
        ));
    }
    Ok(Host { api, raw })
}

/// A generated module's binding to the current host, made on first use and made again when the host changes (a
/// `RexHost` closed and another started): what generated `Module::get()` returns on Android. Holding the `Arc` keeps
/// calling the host it was bound to; call `get()` again after a host change.
pub struct HostCache<T> {
    slot: Mutex<Option<(usize, Arc<T>)>>,
}

impl<T> HostCache<T> {
    pub const fn new() -> Self {
        HostCache { slot: Mutex::new(None) }
    }

    /// The binding for the current host, from `bind` the first time that host is seen.
    pub fn get(&self, bind: impl FnOnce(&Host) -> Result<T>) -> Result<Arc<T>> {
        let host = host()?;
        let mut slot = self.slot.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
        if let Some((id, module)) = slot.as_ref() {
            if *id == host.id() {
                return Ok(module.clone());
            }
        }
        let module = Arc::new(bind(&host)?);
        *slot = Some((host.id(), module.clone()));
        Ok(module)
    }
}

impl<T> Default for HostCache<T> {
    fn default() -> Self {
        Self::new()
    }
}

impl Host {
    /// # Safety
    /// `api` must be `RexHost.apiPointer` and `host` a live `RexHost.nativePointer`.
    pub unsafe fn from_raw(api: i64, host: i64) -> Result<Self> {
        let api = &*(api as usize as *const rex_api);
        check_abi(api.abi_version, api.size)?;
        let _ = API.set(api);
        Ok(Host { api, raw: host as usize as *mut c_void })
    }

    /// The host's identity (its `RexHost.nativePointer`), for telling hosts apart.
    pub fn id(&self) -> usize {
        self.raw as usize
    }

    pub fn module(&self, name: &str) -> Result<Module> {
        let name = cstring(name);
        let mut error = std::ptr::null_mut();
        let raw = unsafe { (self.api.module_bind)(self.raw, name.as_ptr(), &mut error) };
        if raw.is_null() {
            return Err(unsafe { Error::take(self.api, error) });
        }
        Ok(Module { inner: Arc::new(ModuleInner { api: self.api, raw }) })
    }

    /// Whether a shared library whose path contains `name` is mapped into this process.
    pub fn is_library_loaded(&self, name: &str) -> bool {
        let name = cstring(name);
        unsafe { (self.api.is_library_loaded)(name.as_ptr()) != 0 }
    }
}

struct ModuleInner {
    api: &'static rex_api,
    raw: *mut rex_module,
}

unsafe impl Send for ModuleInner {}
unsafe impl Sync for ModuleInner {}

impl Drop for ModuleInner {
    fn drop(&mut self) {
        unsafe { (self.api.module_release)(self.raw) }
    }
}

/// One module instance, as Rex created it. Cheap to clone.
#[derive(Clone)]
pub struct Module {
    inner: Arc<ModuleInner>,
}

/// Which accessor of a member to bind.
#[derive(Clone, Copy, Debug)]
pub enum Kind {
    Function,
    Getter,
    Setter,
}

impl Module {
    /// Binds a member once: `signature` is `shape#fingerprint` from the manifest. Any drift between
    /// it and the Kotlin module fails here, with ERR_REX_DRIFT naming the member.
    pub fn bind(&self, kind: Kind, name: &str, signature: &str) -> Result<Function> {
        let api = self.inner.api;
        let name = cstring(name);
        // A RexBuffer result (`...)X#...`) carries a global reference that an unread Outcome must release.
        let shape = signature.split('#').next().unwrap_or_default();
        let buffer_result = shape.ends_with(")X");
        // A platform-object result (`...)P#...`) is a global reference that an unread Outcome must delete.
        let ref_result = shape.ends_with(")P");
        let signature = cstring(signature);
        let bind = match kind {
            Kind::Function => api.function_bind,
            Kind::Getter => api.getter_bind,
            Kind::Setter => api.setter_bind,
        };
        let mut error = std::ptr::null_mut();
        let raw = unsafe { bind(self.inner.raw, name.as_ptr(), signature.as_ptr(), &mut error) };
        if raw.is_null() {
            return Err(unsafe { Error::take(api, error) });
        }
        Ok(Function { api, raw, buffer_result, ref_result, _module: self.inner.clone() })
    }

    pub fn function(&self, name: &str, signature: &str) -> Result<Function> {
        self.bind(Kind::Function, name, signature)
    }

    /// Subscribes to an `@Event`. The first Rust subscription counts as one more observer of the
    /// event (beside every JavaScript runtime's listeners); dropping the last one removes it.
    /// `handler` runs on the emitting thread.
    pub fn subscribe<T, F>(&self, event: &str, fingerprint: &str, handler: F) -> Result<Subscription>
    where
        T: Decode + 'static,
        F: Fn(Result<T>) + Send + Sync + 'static,
    {
        type Handler = Box<dyn Fn(&[u8]) + Send + Sync>;
        unsafe extern "C" fn on_event(ctx: *mut c_void, data: *const u8, len: usize) {
            let handler = &*(ctx as *const Handler);
            let bytes = if len == 0 { &[][..] } else { std::slice::from_raw_parts(data, len) };
            handler(bytes);
        }
        unsafe extern "C" fn on_drop(ctx: *mut c_void) {
            drop(Box::from_raw(ctx as *mut Handler));
        }
        let handler: Handler = Box::new(move |bytes| handler(T::decode(&mut Reader::new(bytes))));
        let ctx = Box::into_raw(Box::new(handler)) as *mut c_void;

        let api = self.inner.api;
        let event = cstring(event);
        let fingerprint = cstring(fingerprint);
        let mut error = std::ptr::null_mut();
        let id = unsafe {
            (api.subscribe)(self.inner.raw, event.as_ptr(), fingerprint.as_ptr(), on_event, on_drop, ctx, &mut error)
        };
        if id == 0 {
            // A failed subscribe never calls drop: the context is still ours.
            unsafe { on_drop(ctx) };
            return Err(unsafe { Error::take(api, error) });
        }
        Ok(Subscription { module: Some(self.inner.clone()), id, on_drop: None })
    }
}

/// An event subscription. Dropping it unsubscribes; no handler call starts after that.
pub struct Subscription {
    module: Option<Arc<ModuleInner>>,
    id: i64,
    /// For a listener that Rust keeps (a mock's, [`Subscription::from_fn`]): what removes it.
    on_drop: Option<Box<dyn FnOnce() + Send + Sync>>,
}

impl Subscription {
    /// A subscription to a listener that Rust keeps, such as a mock module's: dropping it runs `remove`.
    pub fn from_fn(remove: impl FnOnce() + Send + Sync + 'static) -> Subscription {
        Subscription { module: None, id: 0, on_drop: Some(Box::new(remove)) }
    }
}

impl Drop for Subscription {
    fn drop(&mut self) {
        if let Some(remove) = self.on_drop.take() {
            remove();
        }
        if let Some(module) = &self.module {
            unsafe { (module.api.unsubscribe)(module.raw, self.id) }
        }
    }
}

/// A bound member: a JNI method id resolved once, called with no lookup by name.
#[derive(Clone)]
pub struct Function {
    api: &'static rex_api,
    raw: *const rex_function,
    buffer_result: bool,
    ref_result: bool,
    _module: Arc<ModuleInner>,
}

unsafe impl Send for Function {}
unsafe impl Sync for Function {}

const MAX_SLOTS: usize = 11;

/// One call being assembled: JNI slots in declared order, buffered arguments on this thread's
/// buffer, then the payload length - the trampoline's calling convention.
pub struct Call<'f> {
    function: &'f Function,
    // Only the first `count` are written and read: left uninitialised, so a call does not zero them.
    slots: [MaybeUninit<rex_jvalue>; MAX_SLOTS],
    count: usize,
    writer: Option<Writer>,
    /// Byte-array arguments by slot (`B`); a bit per slot that holds one.
    bytes: [MaybeUninit<rex_bytes>; MAX_SLOTS],
    byte_slots: u32,
}

impl<'f> Call<'f> {
    #[inline]
    pub fn new(function: &'f Function) -> Self {
        Call {
            function,
            slots: [const { MaybeUninit::uninit() }; MAX_SLOTS],
            count: 0,
            writer: None,
            bytes: [const { MaybeUninit::uninit() }; MAX_SLOTS],
            byte_slots: 0,
        }
    }

    #[inline]
    fn slot(mut self, value: rex_jvalue) -> Self {
        self.slots[self.count] = MaybeUninit::new(value);
        self.count += 1;
        self
    }

    #[inline]
    pub fn bool(self, value: bool) -> Self {
        self.slot(rex_jvalue { z: value as u8 })
    }
    #[inline]
    pub fn int(self, value: i32) -> Self {
        self.slot(rex_jvalue { i: value })
    }
    #[inline]
    pub fn long(self, value: i64) -> Self {
        self.slot(rex_jvalue { j: value })
    }
    #[inline]
    pub fn float(self, value: f32) -> Self {
        self.slot(rex_jvalue { f: value })
    }
    #[inline]
    pub fn double(self, value: f64) -> Self {
        self.slot(rex_jvalue { d: value })
    }

    /// A function-typed argument (shape code `f`): Kotlin receives a lambda that calls `closure`.
    #[inline]
    pub fn closure<C: ClosureArg>(self, closure: &C) -> Self {
        self.slot(rex_jvalue { l: closure.raw_closure() })
    }

    /// A `ByteArray` argument (shape code `B`): copied once, into a Kotlin byte[], when the call is made.
    /// It does not use the binary buffer, so it has no 256 KiB limit. `value` must outlive the call.
    #[inline]
    pub fn bytes(mut self, value: &[u8]) -> Self {
        self.bytes[self.count] = MaybeUninit::new(rex_bytes { data: value.as_ptr(), len: value.len() as i64 });
        self.byte_slots |= 1 << self.count;
        self.slot(rex_jvalue { j: 0 })
    }

    /// A primitive-array argument other than bytes (shape codes `N G R U O`: `IntArray`, `LongArray`,
    /// `FloatArray`, `DoubleArray`, `BooleanArray`): copied once, into the JVM
    /// array, when the call is made; no 256 KiB limit. `value` must outlive the call.
    #[inline]
    pub fn array<T: ArrayElement>(mut self, value: &[T]) -> Self {
        self.bytes[self.count] =
            MaybeUninit::new(rex_bytes { data: value.as_ptr() as *const u8, len: value.len() as i64 });
        self.byte_slots |= 1 << self.count;
        self.slot(rex_jvalue { j: 0 })
    }

    /// A Rex buffer argument (shape code `X`): Kotlin receives the same `RexBuffer` object, so the same
    /// memory; nothing is copied. `buffer` must outlive the call. A closed buffer fails the call with
    /// `ERR_REX_BUFFER_CLOSED`.
    #[inline]
    pub fn buffer(self, buffer: &RexBuffer) -> Self {
        self.slot(rex_jvalue { l: buffer.as_raw() })
    }

    /// A platform-object argument (shape code `P`): a [`SharedRef`], or an `Option<&SharedRef>` for a nullable
    /// parameter. Kotlin receives a `RexSharedRef` carrying the same object. `value` must outlive the call.
    #[inline]
    pub fn shared_ref(self, value: impl SharedRefArg) -> Self {
        self.slot(rex_jvalue { l: value.raw_object() })
    }

    /// A buffered argument, encoded now on this thread's buffer.
    #[inline]
    pub fn arg<T: Encode + ?Sized>(mut self, value: &T) -> Self {
        let api = self.function.api;
        let writer = self.writer.get_or_insert_with(|| {
            let mut capacity = 0usize;
            let ptr = unsafe { (api.buffer)(&mut capacity) };
            unsafe { Writer::spilling(ptr, capacity) }
        });
        value.encode(writer);
        self
    }

    fn finish(&mut self) -> Result<()> {
        let mut bits = self.byte_slots;
        while bits != 0 {
            let index = bits.trailing_zeros() as usize;
            bits &= bits - 1;
            // Points into this Call, which stays put until the call returns.
            self.slots[index] = MaybeUninit::new(rex_jvalue { l: self.bytes[index].as_ptr() as *mut c_void });
        }
        if let Some(writer) = &self.writer {
            let length = match writer.spilled() {
                // Over the buffer: Expo's overflow route. The core decodes the arguments into the
                // trampoline's overflow slots now, and -1 tells the trampoline to read them there.
                Some(spill) => {
                    let api = self.function.api;
                    let mut error = std::ptr::null_mut();
                    let status = unsafe {
                        (api.overflow_arguments)(self.function.raw, spill.as_ptr(), spill.len() as i64, &mut error)
                    };
                    if status != 0 {
                        return Err(unsafe { Error::take(api, error) });
                    }
                    -1
                }
                None => writer.position() as i32,
            };
            self.slots[self.count] = MaybeUninit::new(rex_jvalue { i: length });
            self.count += 1;
        }
        Ok(())
    }

    /// Calls the member synchronously, on this thread.
    #[inline]
    pub fn invoke(mut self) -> Result<Outcome> {
        self.finish()?;
        let api = self.function.api;
        let mut result = rex_result { value: rex_jvalue { j: 0 }, data: std::ptr::null(), len: 0, is_null: 0 };
        let mut error = std::ptr::null_mut();
        // The thread's JNIEnv, asked of the VM on every call and never remembered: another library in the process
        // (JNA, jni-rs) may detach this thread between two calls, which leaves a remembered env dead (CoexistenceTest).
        let env = unsafe { (api.current_env)() };
        let status = unsafe {
            (api.call_on)(env, self.function.raw, self.slots.as_ptr() as *const rex_jvalue, &mut result, &mut error)
        };
        if status != 0 {
            return Err(unsafe { Error::take(api, error) });
        }
        let generation = CALLS.with(|calls| {
            let next = calls.get().wrapping_add(1);
            calls.set(next);
            next
        });
        let owns_buffer = self.function.buffer_result && result.is_null == 0;
        let owns_ref = self.function.ref_result && result.is_null == 0;
        Ok(Outcome { result, generation, api, owns_buffer, owns_ref })
    }

    /// Starts an async (`suspend`) member now. Dropping the returned future cancels the Kotlin coroutine; a call that
    /// failed to start fails when awaited.
    pub fn start<T: Decode + Send + 'static>(self) -> AsyncCall<T> {
        AsyncCall { state: Some(self.start_pending()), local: None }
    }

    fn start_pending<T: Decode + Send + 'static>(mut self) -> Result<Pending<T>> {
        self.finish()?;
        let api = self.function.api;
        let shared = Arc::new(Shared::<T> { state: Mutex::new(State { outcome: None, waker: None }) });
        let ctx = Arc::into_raw(shared.clone()) as *mut c_void;
        let mut error = std::ptr::null_mut();
        let id = unsafe {
            (api.call_async)(
                self.function.raw,
                self.slots.as_ptr() as *const rex_jvalue,
                complete::<T>,
                release::<T>,
                ctx,
                &mut error,
            )
        };
        if id == 0 {
            unsafe { release::<T>(ctx) };
            return Err(unsafe { Error::take(api, error) });
        }
        Ok(Pending { api, id, shared, done: false, _result: PhantomData })
    }
}

/// An element type whose slices cross as a JVM primitive array, in the JVM's own layout.
pub trait ArrayElement: Copy + private::Sealed {}
impl ArrayElement for i32 {}
impl ArrayElement for i64 {}
impl ArrayElement for f32 {}
impl ArrayElement for f64 {}
/// A `jboolean`: Rust's `bool` is one byte holding 0 or 1.
impl ArrayElement for bool {}

mod private {
    pub trait Sealed {}
    impl Sealed for i32 {}
    impl Sealed for i64 {}
    impl Sealed for f32 {}
    impl Sealed for f64 {}
    impl Sealed for bool {}
}

/// What a synchronous call returned; read it as the member's result type.
pub struct Outcome {
    result: rex_result,
    /// The thread's call count when this result arrived: buffered and String results point into
    /// per-thread memory the next call on the thread reuses.
    generation: u64,
    api: &'static rex_api,
    /// Whether the result is a RexBuffer reference not yet adopted by `buffer()`: dropping the Outcome
    /// then releases it, so an unread buffer result never leaks.
    owns_buffer: bool,
    /// Whether the result is a platform object's global reference not yet adopted by `shared_ref()`: dropping the
    /// Outcome then deletes it.
    owns_ref: bool,
}

impl Drop for Outcome {
    fn drop(&mut self) {
        if self.owns_ref {
            unsafe { (self.api.ref_delete)(self.result.value.l) }
        }
        if self.owns_buffer {
            let raw = sys::rex_buffer_ref {
                r#ref: unsafe { self.result.value.l },
                data: self.result.data as *mut u8,
                len: self.result.len,
            };
            drop(RexBuffer::from_result(self.api, raw));
        }
    }
}

impl Outcome {
    #[inline]
    pub fn unit(self) {}
    #[inline]
    pub fn bool(self) -> bool {
        unsafe { self.result.value.z != 0 }
    }
    #[inline]
    pub fn int(self) -> i32 {
        unsafe { self.result.value.i }
    }
    #[inline]
    pub fn long(self) -> i64 {
        unsafe { self.result.value.j }
    }
    #[inline]
    pub fn float(self) -> f32 {
        unsafe { self.result.value.f }
    }
    #[inline]
    pub fn double(self) -> f64 {
        unsafe { self.result.value.d }
    }

    fn bytes(&self) -> Result<&[u8]> {
        if CALLS.with(|calls| calls.get()) != self.generation {
            return Err(Error::new(
                "ERR_REX_STALE_RESULT",
                "another call on this thread reused the memory this result pointed into; read a result before making the next call",
            ));
        }
        Ok(if self.result.len == 0 {
            &[]
        } else {
            unsafe { std::slice::from_raw_parts(self.result.data, self.result.len as usize) }
        })
    }

    /// A `String?` returned in a JNI slot.
    pub fn opt_string(self) -> Result<Option<String>> {
        if self.result.is_null != 0 {
            Ok(None)
        } else {
            Ok(Some(String::from_utf8_lossy(self.bytes()?).into_owned()))
        }
    }

    /// A `String` returned in a JNI slot.
    pub fn string(self) -> Result<String> {
        self.opt_string()?.ok_or_else(|| Error::new("ERR_REX_NULL", "a non-null String result was null"))
    }

    /// A `ByteArray` returned in its JNI slot.
    pub fn byte_array(self) -> Result<Vec<u8>> {
        if self.result.is_null != 0 {
            return Err(Error::new("ERR_REX_NULL", "a non-null ByteArray result was null"));
        }
        Ok(self.bytes()?.to_vec())
    }

    /// A `SharedRef<T>?` returned in its JNI slot (shape code `P`): the object it carries.
    pub fn opt_shared_ref(mut self) -> Option<SharedRef> {
        let owned = std::mem::replace(&mut self.owns_ref, false);
        (owned && self.result.is_null == 0).then(|| SharedRef::adopt(self.api, unsafe { self.result.value.l }))
    }

    /// A `SharedRef<T>` returned in its JNI slot (shape code `P`): the object it carries.
    pub fn shared_ref(self) -> Result<SharedRef> {
        self.opt_shared_ref().ok_or_else(|| Error::new("ERR_REX_NULL", "a non-null SharedRef result was null"))
    }

    /// A `RexBuffer` returned in its JNI slot (shape code `X`): an owning handle on the same memory.
    pub fn buffer(mut self) -> Result<RexBuffer> {
        self.owns_buffer = false;
        if self.result.is_null != 0 {
            return Err(Error::new("ERR_REX_NULL", "a non-null RexBuffer result was null"));
        }
        let raw = sys::rex_buffer_ref {
            r#ref: unsafe { self.result.value.l },
            data: self.result.data as *mut u8,
            len: self.result.len,
        };
        RexBuffer::from_result(self.api, raw)
    }

    /// A buffered result.
    #[inline]
    pub fn decode<T: Decode>(self) -> Result<T> {
        T::decode(&mut Reader::new(self.bytes()?))
    }
}

// --- Async --------------------------------------------------------------------------------------

/// What a started call has come to: the result, decoded when Kotlin completed the call.
struct State<T> {
    outcome: Option<Result<T>>,
    waker: Option<Waker>,
}

struct Shared<T> {
    state: Mutex<State<T>>,
}

/// Kotlin completed the call. The result is decoded here, inside `nativeComplete`, while what it lends (a platform
/// object's or a `RexBuffer`'s handle) is still valid: each decoded value holds a reference of its own, so a result
/// nobody awaits is dropped like any value and leaks nothing.
unsafe extern "C" fn complete<T: Decode>(
    ctx: *mut c_void,
    ok: i32,
    data: *const u8,
    len: usize,
    code: *const c_char,
    message: *const c_char,
) {
    let shared = Arc::from_raw(ctx as *const Shared<T>);
    let outcome = if ok != 0 {
        let bytes: &[u8] = if len == 0 { &[] } else { std::slice::from_raw_parts(data, len) };
        T::decode(&mut Reader::new(bytes))
    } else {
        Err(Error::new(
            CStr::from_ptr(code).to_string_lossy().into_owned(),
            CStr::from_ptr(message).to_string_lossy().into_owned(),
        ))
    };
    let waker = {
        let mut state = shared.state.lock().unwrap();
        state.outcome = Some(outcome);
        state.waker.take()
    };
    if let Some(waker) = waker {
        waker.wake();
    }
}

unsafe extern "C" fn release<T>(ctx: *mut c_void) {
    drop(Arc::from_raw(ctx as *const Shared<T>));
}

/// A started async call. Await it for the result; drop it to cancel the Kotlin coroutine.
pub struct Pending<T> {
    api: &'static rex_api,
    id: i64,
    shared: Arc<Shared<T>>,
    done: bool,
    _result: PhantomData<fn() -> T>,
}

impl<T: Decode> Future for Pending<T> {
    type Output = Result<T>;

    fn poll(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<Self::Output> {
        let outcome = {
            let mut state = self.shared.state.lock().unwrap();
            match state.outcome.take() {
                Some(outcome) => outcome,
                None => {
                    state.waker = Some(cx.waker().clone());
                    return Poll::Pending;
                }
            }
        };
        self.done = true;
        Poll::Ready(outcome)
    }
}

impl<T> Drop for Pending<T> {
    fn drop(&mut self) {
        if !self.done {
            // Harmless if it already settled: the core forgets settled ids.
            unsafe { (self.api.cancel)(self.id) }
        }
    }
}

/// The future of an async member, started when the method was called (like a JavaScript promise). Dropping it
/// before it completes cancels the Kotlin coroutine.
pub struct AsyncCall<T> {
    state: Option<Result<Pending<T>>>,
    /// A call that Rust answers (a mock's): its future, polled in place of Kotlin's result.
    local: Option<crate::BoxFuture<T>>,
}

impl<T> Unpin for AsyncCall<T> {}

impl<T: Send + 'static> AsyncCall<T> {
    /// A call that Rust answers with `future`, such as a mock module's.
    pub fn from_future(future: impl Future<Output = Result<T>> + Send + 'static) -> AsyncCall<T> {
        AsyncCall { state: None, local: Some(Box::pin(future)) }
    }

    /// A call that has already finished with `result`.
    pub fn ready(result: Result<T>) -> AsyncCall<T> {
        Self::from_future(std::future::ready(result))
    }
}

impl<T: Decode> Future for AsyncCall<T> {
    type Output = Result<T>;

    fn poll(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<Self::Output> {
        if let Some(local) = self.local.as_mut() {
            return local.as_mut().poll(cx);
        }
        match self.state.as_mut() {
            None => Poll::Ready(Err(Error::new(
                "ERR_REX_POLLED_AFTER_COMPLETION",
                "an AsyncCall was polled after it completed",
            ))),
            Some(Err(_)) => match self.state.take() {
                Some(Err(error)) => Poll::Ready(Err(error)),
                _ => unreachable!(),
            },
            Some(Ok(pending)) => {
                let polled = Pin::new(pending).poll(cx);
                if polled.is_ready() {
                    self.state = None;
                }
                polled
            }
        }
    }
}

impl<T> Unpin for Pending<T> {}

pub use crate::activity::{ActivityChange, ActivityId};

/// A subscription to activity changes ([`on_activity`]); dropping it unsubscribes.
pub struct ActivitySubscription {
    api: &'static rex_api,
    token: i64,
}

impl Drop for ActivitySubscription {
    fn drop(&mut self) {
        unsafe { (self.api.activity_unsubscribe)(self.token) }
    }
}

/// Calls `listener` when an Android activity is created or destroyed: the activity lifecycle that `perActivity`
/// state in Kotlin modules follows, for Rust state kept per activity. The activities alive now are reported
/// `Created` first, before this returns; later changes come on the thread Android runs lifecycle callbacks on (the
/// main thread), each activity's `Created` before its `Destroyed`. A panic in `listener` is caught and dropped.
/// Fails when librex-core is not loaded.
pub fn on_activity(listener: impl Fn(ActivityChange) + Send + Sync + 'static) -> Result<ActivitySubscription> {
    type Listener = Box<dyn Fn(ActivityChange) + Send + Sync>;
    unsafe extern "C" fn call(ctx: *mut c_void, id: i32, created: i32) {
        let listener = &*(ctx as *const Listener);
        let change = if created != 0 {
            ActivityChange::Created(ActivityId(id))
        } else {
            ActivityChange::Destroyed(ActivityId(id))
        };
        let _ = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| listener(change)));
    }
    unsafe extern "C" fn release(ctx: *mut c_void) {
        drop(Box::from_raw(ctx as *mut Listener));
    }
    let api = api()?;
    let ctx = Box::into_raw(Box::new(Box::new(listener) as Listener)) as *mut c_void;
    let token = unsafe { (api.activity_subscribe)(ctx, call, release) };
    Ok(ActivitySubscription { api, token })
}

#[cfg(test)]
mod abi_tests {
    use super::*;

    #[test]
    fn same_version_and_a_table_at_least_as_long_is_accepted() {
        let size = std::mem::size_of::<rex_api>() as u32;
        assert!(check_abi(sys::REX_ANDROID_ABI_VERSION, size).is_ok());
        // A newer core that appended entries: still fine for this crate.
        assert!(check_abi(sys::REX_ANDROID_ABI_VERSION, size + 16).is_ok());
    }

    #[test]
    fn another_major_version_or_a_shorter_table_is_refused() {
        let size = std::mem::size_of::<rex_api>() as u32;
        assert_eq!(check_abi(sys::REX_ANDROID_ABI_VERSION + 1, size).unwrap_err().code, "ERR_REX_ABI");
        assert_eq!(check_abi(sys::REX_ANDROID_ABI_VERSION - 1, size).unwrap_err().code, "ERR_REX_ABI");
        // An older core without the last entries this crate calls.
        assert_eq!(check_abi(sys::REX_ANDROID_ABI_VERSION, size - 8).unwrap_err().code, "ERR_REX_ABI");
    }
}
