//! Platform objects on Android: a JNI global reference to the object a Kotlin `SharedRef<T>` carries, such as a
//! `Surface` that the NDK turns into an `ANativeWindow` (DESIGN.md, "Platform objects").
//!
//! ```ignore
//! let target: rexc::SharedRef = module.output()?;                 // `@Rexc fun output(): SharedRef<Surface>`
//! let env = rexc::android::env()?;                                 // this thread's JNIEnv
//! let window = unsafe { ANativeWindow_fromSurface(env, target.as_raw()) };
//! ```

use std::ffi::c_void;

use super::sys::rexc_api;
use crate::codec::{Decode, Encode, Reader, Writer};
use crate::{Error, Result};

/// A reference to a platform object a module handed over, or one Rust hands to a module: the object a Kotlin
/// `SharedRef<T>` carries, for any `T`. It owns one JNI global reference, so the object stays alive while it lives,
/// on every thread. `Clone` takes another global reference, `Drop` deletes one, on whatever thread it happens.
pub struct SharedRef {
    api: &'static rexc_api,
    raw: *mut c_void,
}

// SAFETY: a JNI global reference is valid on every thread until it is deleted, which only `Drop` does.
unsafe impl Send for SharedRef {}
unsafe impl Sync for SharedRef {}

impl SharedRef {
    /// Takes a new global reference to `object`. `ERR_REXC_NULL` for null; `ERR_REXC_NO_HOST` before Rexc is loaded.
    ///
    /// # Safety
    /// `object` is null or a JNI reference (local or global) that is live and usable on the calling thread.
    pub unsafe fn from_raw(object: *mut c_void) -> Result<SharedRef> {
        Self::new(object, false)
    }

    /// [`SharedRef::from_raw`], then deletes `object`, a local reference: what to do with one a JNI or NDK function
    /// returned on a thread that has no Java frame to free it, such as `ANativeWindow_toSurface`'s result.
    ///
    /// # Safety
    /// `object` is null or a local reference of the calling thread, not used again.
    pub unsafe fn from_local(object: *mut c_void) -> Result<SharedRef> {
        Self::new(object, true)
    }

    unsafe fn new(object: *mut c_void, delete_local: bool) -> Result<SharedRef> {
        if object.is_null() {
            return Err(Error::new("ERR_REXC_NULL", "a SharedRef needs an object, not null"));
        }
        let api = super::api()?;
        let raw = (api.ref_new)(object, delete_local as i32);
        Ok(SharedRef { api, raw })
    }

    /// Takes ownership of a global reference librexc-core made for Rust (a `P` result).
    pub(crate) fn adopt(api: &'static rexc_api, global: *mut c_void) -> SharedRef {
        SharedRef { api, raw: global }
    }

    /// The object, as a JNI reference (`jobject`): a global reference, valid on every thread while `self` lives. Use
    /// it with the calling thread's env, [`crate::android::env`]; don't delete it.
    pub fn as_raw(&self) -> *mut c_void {
        self.raw
    }

    /// Gives up the global reference without deleting it: the caller deletes it (`DeleteGlobalRef`).
    pub fn into_raw(self) -> *mut c_void {
        let raw = self.raw;
        std::mem::forget(self);
        raw
    }
}

impl Clone for SharedRef {
    fn clone(&self) -> Self {
        SharedRef { api: self.api, raw: unsafe { (self.api.ref_new)(self.raw, 0) } }
    }
}

impl Drop for SharedRef {
    fn drop(&mut self) {
        unsafe { (self.api.ref_delete)(self.raw) }
    }
}

impl std::fmt::Debug for SharedRef {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "SharedRef({:p})", self.raw)
    }
}

/// In the binary buffer (a closure's result): a new global reference that Kotlin adopts when it reads the result.
impl Encode for SharedRef {
    fn encode(&self, out: &mut Writer) {
        let given = unsafe { (self.api.ref_new)(self.raw, 0) };
        out.put_i64(given as i64);
    }
}

/// From the binary buffer (a closure's argument, an event's payload): a handle Kotlin lent for the call, of which this
/// takes a reference of its own.
impl Decode for SharedRef {
    fn decode(input: &mut Reader<'_>) -> Result<Self> {
        let handle = input.i64()? as usize as *mut c_void;
        if handle.is_null() {
            return Err(Error::decode("a SharedRef handle was null"));
        }
        let api = super::api()?;
        Ok(SharedRef { api, raw: unsafe { (api.ref_new)(handle, 0) } })
    }
}

/// What a `P` argument slot takes: a [`SharedRef`], or `None` for a nullable parameter.
pub trait SharedRefArg {
    fn raw_object(&self) -> *mut c_void;
}

impl SharedRefArg for &SharedRef {
    fn raw_object(&self) -> *mut c_void {
        self.raw
    }
}

impl SharedRefArg for Option<&SharedRef> {
    fn raw_object(&self) -> *mut c_void {
        self.map_or(std::ptr::null_mut(), |r| r.raw)
    }
}
