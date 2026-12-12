//! Rex buffers on Android: memory Kotlin and Rust share without copying (DESIGN.md, "Buffers").
//!
//! A [`RexBuffer`] is Rust's owning handle on a Kotlin `dev.improve.rex.RexBuffer`: a JNI global
//! reference, and the address and length of its memory, read once when Rust took hold of it. ART
//! frees the memory only when no Kotlin reference and no global reference is left, so while a
//! `RexBuffer` (or a clone) lives the memory stays valid at the same address, whatever Kotlin does.
//!
//! Views come from [`rex_buffer`]: `buffer.view::<Wrist>()` checks once that the buffer is open, large
//! enough, aligned and holds that layout (recorded in the Kotlin object, so a Kotlin view generated
//! from another layout fails there, or here, naming the field), then every field access is one atomic
//! load or store, with no call.

use std::ffi::{c_char, c_void, CStr, CString};

use rex_buffer::{Recorded, Region};

use super::sys::{rex_api, rex_buffer_api, rex_buffer_ref, REX_BUFFER_API_VERSION};
use super::Host;
use crate::{Error, Result};

/// Rust's handle on a Kotlin `RexBuffer`. `Clone` takes another global reference; `Drop` lets go of
/// one. Sendable and shareable: a global reference is valid on every thread.
pub struct RexBuffer {
    api: &'static rex_api,
    buffers: &'static rex_buffer_api,
    raw: rex_buffer_ref,
}

// SAFETY: a JNI global reference may be used from any thread; the memory is only accessed atomically
// (rex_buffer's region contract) or through its unsafe slice functions.
unsafe impl Send for RexBuffer {}
unsafe impl Sync for RexBuffer {}

pub(crate) fn buffers(api: &'static rex_api) -> Result<&'static rex_buffer_api> {
    let table = unsafe { &*(api.buffers)() };
    if table.version != REX_BUFFER_API_VERSION || (table.size as usize) < std::mem::size_of::<rex_buffer_api>() {
        return Err(Error::new(
            "ERR_REX_ABI",
            format!(
                "librex-core's buffer table is version {} ({} bytes), this crate's {REX_BUFFER_API_VERSION}",
                table.version, table.size
            ),
        ));
    }
    Ok(table)
}

impl RexBuffer {
    /// A new zeroed buffer of `len` bytes, allocated by Kotlin (`ByteBuffer.allocateDirect`), on the process's host
    /// (`rex::android::init`).
    pub fn allocate(len: usize) -> Result<RexBuffer> {
        Self::allocate_in(&super::host()?, len)
    }

    pub fn allocate_in(host: &Host, len: usize) -> Result<RexBuffer> {
        let buffers = buffers(host.api)?;
        let mut raw = rex_buffer_ref { r#ref: std::ptr::null_mut(), data: std::ptr::null_mut(), len: 0 };
        let mut error = std::ptr::null_mut();
        if unsafe { (buffers.allocate)(len as i64, &mut raw, &mut error) } != 0 {
            return Err(unsafe { Error::take(host.api, error) });
        }
        Ok(RexBuffer { api: host.api, buffers, raw })
    }

    /// Takes hold of a `RexBuffer` object Kotlin handed to a JNI function (a local or global
    /// reference): fails when it is closed.
    ///
    /// # Safety
    /// `object` is a live JNI reference to a `dev.improve.rex.RexBuffer`, valid on this thread.
    pub unsafe fn adopt(host: &Host, object: *mut c_void) -> Result<RexBuffer> {
        let buffers = buffers(host.api)?;
        let mut raw = rex_buffer_ref { r#ref: std::ptr::null_mut(), data: std::ptr::null_mut(), len: 0 };
        let mut error = std::ptr::null_mut();
        if (buffers.adopt)(object, &mut raw, &mut error) != 0 {
            return Err(Error::take(host.api, error));
        }
        Ok(RexBuffer { api: host.api, buffers, raw })
    }

    /// Wraps the owning reference a call result carried (shape code `X`).
    pub(crate) fn from_result(api: &'static rex_api, raw: rex_buffer_ref) -> Result<RexBuffer> {
        let buffers = buffers(api);
        match buffers {
            Ok(buffers) => Ok(RexBuffer { api, buffers, raw }),
            Err(error) => Err(error),
        }
    }

    /// The JNI global reference, for a call slot (`X`): valid while `self` lives.
    #[inline]
    pub fn as_raw(&self) -> *mut c_void {
        self.raw.r#ref
    }

    /// Retires the buffer for every side: no new view, no hand-over. Views already made keep working;
    /// the memory stays until the last holder lets go.
    pub fn close(&self) {
        unsafe { (self.buffers.close)(self.raw.r#ref) }
    }

    pub fn is_closed(&self) -> bool {
        unsafe { (self.buffers.is_closed)(self.raw.r#ref) != 0 }
    }
}

/// From the binary buffer (an async member's result): a handle Kotlin lent until the call completes, of which this
/// takes a reference of its own. Fails for a closed buffer, as a hand-over does.
impl crate::Decode for RexBuffer {
    fn decode(input: &mut crate::Reader<'_>) -> Result<Self> {
        let handle = input.i64()? as usize as *mut c_void;
        if handle.is_null() {
            return Err(Error::decode("a RexBuffer handle was null"));
        }
        let api = super::api()?;
        let buffers = buffers(api)?;
        let mut raw = rex_buffer_ref { r#ref: std::ptr::null_mut(), data: std::ptr::null_mut(), len: 0 };
        let mut error = std::ptr::null_mut();
        if unsafe { (buffers.adopt)(handle, &mut raw, &mut error) } != 0 {
            return Err(unsafe { Error::take(api, error) });
        }
        Ok(RexBuffer { api, buffers, raw })
    }
}

impl Clone for RexBuffer {
    fn clone(&self) -> Self {
        let r#ref = unsafe { (self.buffers.retain)(self.raw.r#ref) };
        RexBuffer { api: self.api, buffers: self.buffers, raw: rex_buffer_ref { r#ref, ..self.raw } }
    }
}

impl Drop for RexBuffer {
    fn drop(&mut self) {
        unsafe { (self.buffers.release)(self.raw.r#ref) }
    }
}

impl std::fmt::Debug for RexBuffer {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "RexBuffer({} bytes at {:p})", self.raw.len, self.raw.data)
    }
}

// SAFETY: the memory is a direct ByteBuffer's: it never moves, and the global reference keeps it alive
// while `self` lives; RexBuffers.cpp refuses memory that is not 8-aligned.
unsafe impl Region for RexBuffer {
    #[inline]
    fn as_ptr(&self) -> *mut u8 {
        self.raw.data
    }

    #[inline]
    fn len(&self) -> usize {
        self.raw.len as usize
    }

    fn record_layout(&self, canonical: &str) -> Recorded {
        let text = CString::new(canonical).expect("layout text has no NUL");
        let mut recorded: *mut c_char = std::ptr::null_mut();
        match unsafe { (self.buffers.record_layout)(self.raw.r#ref, text.as_ptr(), &mut recorded) } {
            0 => Recorded::Same,
            1 => Recorded::Closed,
            _ => {
                let other = if recorded.is_null() {
                    String::new()
                } else {
                    let other = unsafe { CStr::from_ptr(recorded) }.to_string_lossy().into_owned();
                    unsafe { (self.api.string_free)(recorded) };
                    other
                };
                Recorded::Other(other)
            }
        }
    }

    /// The descriptor's address is the key: one layout's in this library, never reused while it is loaded. The
    /// buffer remembers the last key checked, so a view made every frame costs two field reads, not a string.
    fn record_layout_of(&self, desc: &'static rex_buffer::LayoutDesc) -> Recorded {
        let key = desc as *const rex_buffer::LayoutDesc as i64;
        match unsafe { (self.buffers.layout_known)(self.raw.r#ref, key) } {
            0 => Recorded::Same,
            1 => Recorded::Closed,
            _ => {
                let recorded = self.record_layout(&desc.canonical());
                if recorded == Recorded::Same {
                    unsafe { (self.buffers.layout_remember)(self.raw.r#ref, key) };
                }
                recorded
            }
        }
    }

    fn other_side(&self) -> &'static str {
        "the Kotlin side"
    }
}
