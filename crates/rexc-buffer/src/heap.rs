use std::alloc::{alloc_zeroed, dealloc, Layout as AllocLayout};
use std::ptr::NonNull;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};

use crate::error::{Error, ERR_RANGE};
use crate::region::{Recorded, Region, MAX_SIZE};

/// A region only Rust allocates: zeroed, 64-aligned, shared by its clones. It has the same contract
/// as a platform buffer, so the views and their tests (run under Miri) need no Kotlin or Swift.
#[derive(Clone)]
pub struct HeapRegion {
    inner: Arc<HeapInner>,
}

struct HeapInner {
    ptr: NonNull<u8>,
    len: usize,
    layout: Mutex<Option<String>>,
    closed: AtomicBool,
}

// SAFETY: the memory is only accessed atomically (or under the unsafe slice contract).
unsafe impl Send for HeapInner {}
unsafe impl Sync for HeapInner {}

const HEAP_ALIGN: usize = 64;

impl HeapRegion {
    pub fn new(len: usize) -> Result<Self, Error> {
        if len > MAX_SIZE {
            return Err(Error::new(ERR_RANGE, format!("{len} bytes is over the {MAX_SIZE}-byte limit")));
        }
        let layout = AllocLayout::from_size_align(len.max(1), HEAP_ALIGN).expect("layout");
        // SAFETY: non-zero size.
        let ptr = NonNull::new(unsafe { alloc_zeroed(layout) })
            .ok_or_else(|| Error::new("ERR_REXC_OUT_OF_MEMORY", format!("{len} bytes")))?;
        Ok(HeapRegion {
            inner: Arc::new(HeapInner { ptr, len, layout: Mutex::new(None), closed: AtomicBool::new(false) }),
        })
    }

    /// Retires the region: no new view (DESIGN.md, "Buffers"). Existing views keep working.
    pub fn close(&self) {
        self.inner.closed.store(true, Ordering::Release);
    }

    pub fn is_closed(&self) -> bool {
        self.inner.closed.load(Ordering::Acquire)
    }

    /// How many holders share the memory.
    pub fn holders(&self) -> usize {
        Arc::strong_count(&self.inner)
    }
}

impl Drop for HeapInner {
    fn drop(&mut self) {
        let layout = AllocLayout::from_size_align(self.len.max(1), HEAP_ALIGN).expect("layout");
        // SAFETY: allocated in `new` with this layout.
        unsafe { dealloc(self.ptr.as_ptr(), layout) }
    }
}

unsafe impl Region for HeapRegion {
    fn as_ptr(&self) -> *mut u8 {
        self.inner.ptr.as_ptr()
    }

    fn len(&self) -> usize {
        self.inner.len
    }

    fn record_layout(&self, canonical: &str) -> Recorded {
        if self.is_closed() {
            return Recorded::Closed;
        }
        let mut layout = self.inner.layout.lock().unwrap_or_else(|e| e.into_inner());
        match layout.as_deref() {
            None => {
                *layout = Some(canonical.to_string());
                Recorded::Same
            }
            Some(recorded) if recorded == canonical => Recorded::Same,
            Some(recorded) => Recorded::Other(recorded.to_string()),
        }
    }

    fn other_side(&self) -> &'static str {
        "another Rust view"
    }
}
