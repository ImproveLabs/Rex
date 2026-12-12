//! Platform objects on Apple platforms: one retain of the object an Expo `SharedRef<PointerType>` carries, its
//! `pointer` (DESIGN.md, "Platform objects"). Only Rust's half exists: no Swift module declares a `SharedRef` member
//! for Rust yet, so nothing on the Swift side hands one over (see DESIGN.md).

use std::ffi::c_void;

use crate::codec::{Decode, Encode, Reader, Writer};
use crate::{Error, Result};

#[link(name = "objc")]
extern "C" {
    fn objc_retain(object: *mut c_void) -> *mut c_void;
    fn objc_release(object: *mut c_void);
}

/// A reference to a platform object: an Objective-C object or a toll-free bridged Core Foundation one. It owns one
/// retain, so the object stays alive while it lives. `Clone` retains, `Drop` releases.
pub struct SharedRef {
    raw: *mut c_void,
}

// SAFETY: retain and release are thread-safe; what the object allows on which thread is the caller's to respect, as
// with the Android backend's global reference.
unsafe impl Send for SharedRef {}
unsafe impl Sync for SharedRef {}

impl SharedRef {
    /// Retains `object`. `ERR_REX_NULL` for null.
    ///
    /// # Safety
    /// `object` is null or a live Objective-C (or toll-free bridged) object.
    pub unsafe fn from_raw(object: *mut c_void) -> Result<SharedRef> {
        if object.is_null() {
            return Err(null());
        }
        Ok(SharedRef { raw: objc_retain(object) })
    }

    /// Adopts a +1 reference (`Unmanaged.passRetained`, a `Create`/`Copy` function's result) without retaining.
    ///
    /// # Safety
    /// `object` is null or a live object whose one retain the caller gives up.
    pub unsafe fn from_retained(object: *mut c_void) -> Result<SharedRef> {
        if object.is_null() {
            return Err(null());
        }
        Ok(SharedRef { raw: object })
    }

    /// The object pointer (`id`), valid while `self` lives. Don't release it.
    pub fn as_ptr(&self) -> *mut c_void {
        self.raw
    }

    /// Gives up the retain without releasing it: the caller releases it.
    pub fn into_raw(self) -> *mut c_void {
        let raw = self.raw;
        std::mem::forget(self);
        raw
    }
}

fn null() -> Error {
    Error::new("ERR_REX_NULL", "a SharedRef needs an object, not null")
}

impl Clone for SharedRef {
    fn clone(&self) -> Self {
        SharedRef { raw: unsafe { objc_retain(self.raw) } }
    }
}

impl Drop for SharedRef {
    fn drop(&mut self) {
        unsafe { objc_release(self.raw) }
    }
}

impl std::fmt::Debug for SharedRef {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "SharedRef({:p})", self.raw)
    }
}

/// Given (a closure's result): a +1 pointer that the receiver adopts (`takeRetainedValue`).
impl Encode for SharedRef {
    fn encode(&self, out: &mut Writer) {
        let given = unsafe { objc_retain(self.raw) };
        out.put_i64(given as i64);
    }
}

/// Lent (a closure's argument, an event's payload): a +0 pointer valid for the call, of which this takes a retain.
impl Decode for SharedRef {
    fn decode(input: &mut Reader<'_>) -> Result<Self> {
        let pointer = input.i64()? as usize as *mut c_void;
        if pointer.is_null() {
            return Err(Error::decode("a SharedRef pointer was null"));
        }
        Ok(SharedRef { raw: unsafe { objc_retain(pointer) } })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[link(name = "CoreFoundation", kind = "framework")]
    extern "C" {
        fn CFStringCreateWithCString(allocator: *const c_void, text: *const i8, encoding: u32) -> *mut c_void;
        fn CFGetRetainCount(object: *const c_void) -> isize;
        fn CFRelease(object: *const c_void);
    }

    const UTF8: u32 = 0x0800_0100;

    #[test]
    fn a_shared_ref_owns_one_retain_and_round_trips_through_the_buffer() {
        // A heap CFString (not a constant one, whose retain count is pinned).
        let object = unsafe { CFStringCreateWithCString(std::ptr::null(), c"a platform object 123".as_ptr(), UTF8) };
        let count = || unsafe { CFGetRetainCount(object) };
        assert_eq!(count(), 1);

        let first = unsafe { SharedRef::from_raw(object) }.unwrap();
        assert_eq!(count(), 2);
        let second = first.clone();
        assert_eq!(count(), 3);
        drop(second);
        assert_eq!(count(), 2);

        // Encoded: one more retain, given to the reader; decoded from a lent pointer: one of its own.
        let mut writer = Writer::new();
        first.encode(&mut writer);
        assert_eq!(count(), 3);
        let bytes = writer.into_bytes();
        let decoded = SharedRef::decode(&mut Reader::new(&bytes)).unwrap();
        assert_eq!(decoded.as_ptr(), object);
        assert_eq!(count(), 4);
        drop(decoded);
        unsafe { objc_release(object) }; // the given retain, as the reader would
        drop(first);
        assert_eq!(count(), 1);

        assert!(unsafe { SharedRef::from_raw(std::ptr::null_mut()) }.is_err());
        unsafe { CFRelease(object) };
    }
}
