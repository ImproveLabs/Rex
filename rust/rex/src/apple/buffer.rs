//! Rex buffers on Apple platforms: `RexBuffer` holds one reference to a block of RexCoreC
//! (`rex_buffers.h`), the memory Swift's `RexBuffer` holds too. It crosses a `@Rex` call by address,
//! carrying one reference (DESIGN.md, "Buffers"). A mock build (the `mock` feature), which links no Swift and so no
//! RexCoreC, has the same blocks in Rust (`blocks`).
use std::ffi::{c_char, c_void, CStr};
use std::ptr::NonNull;

use rex_buffer::{Recorded, Region};

use crate::{Decode, Encode, Error, Reader, Result, Writer};

#[cfg(not(feature = "mock"))]
extern "C" {
    fn rex_buffer_new(len: usize) -> *mut c_void;
    fn rex_buffer_retain(buffer: *mut c_void);
    fn rex_buffer_release(buffer: *mut c_void);
    fn rex_buffer_data(buffer: *const c_void) -> *mut u8;
    fn rex_buffer_len(buffer: *const c_void) -> usize;
    fn rex_buffer_holders(buffer: *const c_void) -> u32;
    fn rex_buffer_close(buffer: *mut c_void);
    fn rex_buffer_is_closed(buffer: *const c_void) -> bool;
    fn rex_buffer_record_layout(
        buffer: *mut c_void,
        layout: *const c_char,
        len: usize,
        recorded: *mut *const c_char,
    ) -> i32;
    fn rex_buffer_live_blocks() -> i64;
}

/// With `mock`, no Swift package is linked, so neither is RexCoreC: these are its blocks (`rex_buffers.c`) in Rust,
/// with the same header, 64-aligned data, count, close flag and recorded layout, so a mock build allocates, shares and
/// frees buffers itself.
#[cfg(feature = "mock")]
#[allow(clippy::missing_safety_doc)]
mod blocks {
    use std::alloc::{alloc_zeroed, dealloc, Layout};
    use std::ffi::{c_char, c_void, CStr, CString};
    use std::sync::atomic::{fence, AtomicBool, AtomicI64, AtomicPtr, AtomicU32, Ordering};

    /// The first 64 bytes of a block; the data follows.
    struct Header {
        count: AtomicU32,
        closed: AtomicBool,
        layout: AtomicPtr<c_char>,
        len: usize,
    }

    const HEADER: usize = 64;
    const _: () = assert!(std::mem::size_of::<Header>() <= HEADER);

    static LIVE_BLOCKS: AtomicI64 = AtomicI64::new(0);

    fn memory_layout(len: usize) -> Option<Layout> {
        Layout::from_size_align(HEADER.checked_add(len)?, 64).ok()
    }

    unsafe fn header<'a>(block: *const c_void) -> &'a Header {
        &*(block as *const Header)
    }

    pub unsafe fn rex_buffer_new(len: usize) -> *mut c_void {
        let Some(layout) = memory_layout(len) else { return std::ptr::null_mut() };
        let memory = alloc_zeroed(layout);
        if memory.is_null() {
            return std::ptr::null_mut();
        }
        let header = Header {
            count: AtomicU32::new(1),
            closed: AtomicBool::new(false),
            layout: AtomicPtr::new(std::ptr::null_mut()),
            len,
        };
        (memory as *mut Header).write(header);
        LIVE_BLOCKS.fetch_add(1, Ordering::Relaxed);
        memory as *mut c_void
    }

    pub unsafe fn rex_buffer_retain(block: *mut c_void) {
        header(block).count.fetch_add(1, Ordering::Relaxed);
    }

    pub unsafe fn rex_buffer_release(block: *mut c_void) {
        let header = header(block);
        if header.count.fetch_sub(1, Ordering::Release) != 1 {
            return;
        }
        fence(Ordering::Acquire);
        let layout = header.layout.load(Ordering::Relaxed);
        if !layout.is_null() {
            drop(CString::from_raw(layout));
        }
        let memory = memory_layout(header.len).expect("the block was allocated with this layout");
        dealloc(block as *mut u8, memory);
        LIVE_BLOCKS.fetch_sub(1, Ordering::Relaxed);
    }

    pub unsafe fn rex_buffer_data(block: *const c_void) -> *mut u8 {
        (block as *mut u8).add(HEADER)
    }

    pub unsafe fn rex_buffer_len(block: *const c_void) -> usize {
        header(block).len
    }

    pub unsafe fn rex_buffer_holders(block: *const c_void) -> u32 {
        header(block).count.load(Ordering::Relaxed)
    }

    pub unsafe fn rex_buffer_close(block: *mut c_void) {
        header(block).closed.store(true, Ordering::Release);
    }

    pub unsafe fn rex_buffer_is_closed(block: *const c_void) -> bool {
        header(block).closed.load(Ordering::Acquire)
    }

    /// 0 when the block holds `layout` now, 1 when it holds another (`*recorded`), 2 when it is closed.
    pub unsafe fn rex_buffer_record_layout(
        block: *mut c_void,
        layout: *const c_char,
        len: usize,
        recorded: *mut *const c_char,
    ) -> i32 {
        if rex_buffer_is_closed(block) {
            return 2;
        }
        let header = header(block);
        let text = std::slice::from_raw_parts(layout as *const u8, len);
        let mut current = header.layout.load(Ordering::Acquire);
        if current.is_null() {
            let Ok(copy) = CString::new(text) else { return 2 };
            let copy = copy.into_raw();
            match header.layout.compare_exchange(std::ptr::null_mut(), copy, Ordering::AcqRel, Ordering::Acquire) {
                Ok(_) => return 0,
                // Another thread recorded first: compare with what it recorded.
                Err(theirs) => {
                    drop(CString::from_raw(copy));
                    current = theirs;
                }
            }
        }
        if CStr::from_ptr(current).to_bytes() == text {
            return 0;
        }
        *recorded = current;
        1
    }

    pub unsafe fn rex_buffer_live_blocks() -> i64 {
        LIVE_BLOCKS.load(Ordering::Relaxed)
    }
}
#[cfg(feature = "mock")]
use blocks::*;

/// Memory shared with Swift: one reference to a RexCoreC block. `Clone` adds a reference, `Drop` releases one;
/// the block is freed when the last reference on either side goes.
pub struct RexBuffer {
    block: NonNull<c_void>,
    data: *mut u8,
    len: usize,
}

// The block's count is atomic and its memory is shared under the region contract (rex_buffer).
unsafe impl Send for RexBuffer {}
unsafe impl Sync for RexBuffer {}

impl RexBuffer {
    /// A new zeroed buffer of `len` bytes (64-aligned), in memory of RexCoreC's.
    pub fn allocate(len: usize) -> Result<RexBuffer> {
        let block = NonNull::new(unsafe { rex_buffer_new(len) })
            .ok_or_else(|| Error::new("ERR_REX_OUT_OF_MEMORY", format!("no memory for a RexBuffer of {len} bytes")))?;
        Ok(unsafe { RexBuffer::adopt(block) })
    }

    /// Takes over one reference to `block`.
    ///
    /// # Safety
    /// `block` is a live RexCoreC block, and the caller gives up one reference to it.
    pub unsafe fn adopt(block: NonNull<c_void>) -> RexBuffer {
        RexBuffer { block, data: rex_buffer_data(block.as_ptr()), len: rex_buffer_len(block.as_ptr()) }
    }

    pub fn block(&self) -> NonNull<c_void> {
        self.block
    }

    /// Retires the buffer on every side: no new view, no hand-over. Views made before keep working.
    pub fn close(&self) {
        unsafe { rex_buffer_close(self.block.as_ptr()) }
    }

    pub fn is_closed(&self) -> bool {
        unsafe { rex_buffer_is_closed(self.block.as_ptr()) }
    }

    /// The references held now, on both sides.
    pub fn holders(&self) -> u32 {
        unsafe { rex_buffer_holders(self.block.as_ptr()) }
    }

    /// The number of blocks alive in the process (tests).
    pub fn live_blocks() -> i64 {
        unsafe { rex_buffer_live_blocks() }
    }
}

impl Clone for RexBuffer {
    fn clone(&self) -> Self {
        unsafe { rex_buffer_retain(self.block.as_ptr()) };
        RexBuffer { block: self.block, data: self.data, len: self.len }
    }
}

impl Drop for RexBuffer {
    fn drop(&mut self) {
        unsafe { rex_buffer_release(self.block.as_ptr()) }
    }
}

impl std::fmt::Debug for RexBuffer {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "RexBuffer({} bytes at {:p}{})", self.len, self.data, if self.is_closed() { ", closed" } else { "" })
    }
}

/// A buffer crosses as its block address with one reference, which the receiver adopts.
impl Encode for RexBuffer {
    fn encode(&self, writer: &mut Writer) {
        unsafe { rex_buffer_retain(self.block.as_ptr()) };
        (self.block.as_ptr() as usize as u64).encode(writer);
    }
}

impl Decode for RexBuffer {
    fn decode(reader: &mut Reader<'_>) -> Result<Self> {
        let raw = u64::decode(reader)? as usize;
        let block = NonNull::new(raw as *mut c_void).ok_or_else(|| Error::decode("a null RexBuffer"))?;
        Ok(unsafe { RexBuffer::adopt(block) })
    }
}

unsafe impl Region for RexBuffer {
    fn as_ptr(&self) -> *mut u8 {
        self.data
    }

    fn len(&self) -> usize {
        self.len
    }

    fn record_layout(&self, canonical: &str) -> Recorded {
        let mut recorded: *const c_char = std::ptr::null();
        match unsafe {
            rex_buffer_record_layout(
                self.block.as_ptr(),
                canonical.as_ptr() as *const c_char,
                canonical.len(),
                &mut recorded,
            )
        } {
            0 => Recorded::Same,
            1 => Recorded::Other(unsafe { CStr::from_ptr(recorded) }.to_string_lossy().into_owned()),
            _ => Recorded::Closed,
        }
    }

    fn other_side(&self) -> &'static str {
        "the Swift side"
    }
}
