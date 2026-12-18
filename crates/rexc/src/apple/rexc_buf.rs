use std::ffi::c_void;

// MARK: - C ABI

extern "C" {
    fn free(ptr: *mut c_void);
}

/// `rexc_buf` of `rexc_apple.h`: bytes allocated with malloc (by Swift, or by Rust for a closure's result), which
/// dropping frees with libc `free`, as `rexc_apple_buf_free` does: no Swift runtime, so a mock build frees them too.
#[repr(C)]
pub struct RexcBuf {
    pub ptr: *mut u8,
    pub len: usize,
    pub cap: usize,
}

impl RexcBuf {
    pub const fn empty() -> Self {
        RexcBuf { ptr: std::ptr::null_mut(), len: 0, cap: 0 }
    }

    pub fn as_slice(&self) -> &[u8] {
        if self.ptr.is_null() {
            &[]
        } else {
            unsafe { std::slice::from_raw_parts(self.ptr, self.len) }
        }
    }
}

impl Drop for RexcBuf {
    #[inline]
    fn drop(&mut self) {
        if !self.ptr.is_null() {
            unsafe { free(self.ptr as *mut c_void) };
        }
    }
}
