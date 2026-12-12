//! Rex buffers: memory that Kotlin or Swift and Rust share without copying, and the typed views over
//! it, for both Rex platforms (`rex::android`, `rex::apple`). The design is in DESIGN.md, "Buffers".
//!
//! # The region contract
//!
//! A [`Region`] is memory the other side may read and write at any time. Rust therefore never forms
//! `&[u8]`, `&mut [u8]` or `&T` over it (except through the `unsafe` [`Bytes::as_slice`] family):
//!
//! - A view's field accessors ([`Scalar::get`], [`Scalar::set`]) are one atomic access of the field's
//!   width, relaxed unless asked otherwise. On arm64 and x86_64 that is a plain load or store.
//! - The other side accesses each field only at its declared offset and width, as one aligned access,
//!   and never writes overlapping bytes with another width while Rust may access them. Rex's
//!   generated Kotlin and Swift views do exactly that.
//! - Consistency across fields needs a phase handover: a call (the native side writes, then calls or
//!   returns; Rust reads after), or a `sync` field written with Release after the payload and read
//!   with Acquire before it.
//!
//! Under this contract no access in this crate is undefined behaviour, whatever the other side does
//! concurrently; at worst a value is stale.

#[cfg(target_endian = "big")]
compile_error!("Rex buffers are little-endian; big-endian targets are not supported");

pub mod codegen;
pub mod layout;

pub use layout::{describe_drift, Array, Atom, Field, FieldDesc, Kind, Layout, LayoutDesc, Scalar};

use std::alloc::{alloc_zeroed, dealloc, Layout as AllocLayout};
use std::fmt;
use std::marker::PhantomData;
use std::ptr::NonNull;
use std::sync::atomic::{AtomicBool, AtomicU64, AtomicU8, Ordering};
use std::sync::{Arc, Mutex};

/// The largest buffer: a JVM `ByteBuffer`'s capacity is an `Int`, so both platforms stop there.
pub const MAX_SIZE: usize = i32::MAX as usize;

/// A failure with a code, the same on every side.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Error {
    pub code: String,
    pub message: String,
}

impl Error {
    pub fn new(code: &str, message: impl Into<String>) -> Self {
        Error { code: code.to_string(), message: message.into() }
    }
}

impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}: {}", self.code, self.message)
    }
}

impl std::error::Error for Error {}

pub const ERR_CLOSED: &str = "ERR_REX_BUFFER_CLOSED";
pub const ERR_LAYOUT_DRIFT: &str = "ERR_REX_LAYOUT_DRIFT";
pub const ERR_TOO_SMALL: &str = "ERR_REX_BUFFER_TOO_SMALL";
pub const ERR_MISALIGNED: &str = "ERR_REX_BUFFER_MISALIGNED";
pub const ERR_RANGE: &str = "ERR_REX_BUFFER_RANGE";

/// What recording a layout in a buffer found.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Recorded {
    /// The buffer had no layout and now has this one, or already had exactly this one.
    Same,
    /// The buffer was closed: no new view may be made.
    Closed,
    /// The buffer holds another layout (its canonical text).
    Other(String),
}

/// Memory shared with another language, which keeps it alive while this value lives.
///
/// # Safety
/// `as_ptr()..as_ptr() + len()` must stay valid, at the same address, for as long as `self` lives,
/// and be aligned to at least 8.
pub unsafe trait Region {
    fn as_ptr(&self) -> *mut u8;
    fn len(&self) -> usize;
    fn is_empty(&self) -> bool {
        self.len() == 0
    }
    /// Records `canonical` as the buffer's layout if it has none; otherwise reports what it holds.
    /// The record lives with the memory, so every side's views share it.
    fn record_layout(&self, canonical: &str) -> Recorded;
    /// Records `desc`'s layout: [`record_layout`](Region::record_layout) of its canonical text. A region whose other
    /// side can remember a layout it already checked overrides this to skip building and sending the text, which
    /// costs more than the rest of a view (Android keeps the descriptor's address in the buffer).
    fn record_layout_of(&self, desc: &'static LayoutDesc) -> Recorded {
        self.record_layout(&desc.canonical())
    }
    /// Who records layouts besides Rust, for messages: "the Kotlin side", "the Swift side".
    fn other_side(&self) -> &'static str {
        "the other side"
    }
}

/// What every [`Region`] offers.
pub trait RegionExt: Region {
    /// A typed view: checks once that the buffer is open, large enough and aligned, and that its
    /// recorded layout is `L`'s (recording it when none is). A drift names the field.
    fn view<L: Layout>(&self) -> Result<L::Ref<'_>, Error> {
        // SAFETY: Region's contract; the view borrows self.
        unsafe { bind::<L>(self.as_ptr(), self.len(), || self.record_layout_of(L::DESC), self.other_side()) }
    }

    /// Raw byte access (bulk copies).
    fn bytes(&self) -> Bytes<'_> {
        Bytes { ptr: self.as_ptr(), len: self.len(), _region: PhantomData }
    }
}

impl<R: Region + ?Sized> RegionExt for R {}

/// Binds layout `L` at `ptr`: the checks behind [`RegionExt::view`], for platform crates whose
/// buffers record layouts their own way.
///
/// # Safety
/// `ptr..ptr + len` stays valid for `'a` under the region contract.
pub unsafe fn bind<'a, L: Layout>(
    ptr: *mut u8,
    len: usize,
    record: impl FnOnce() -> Recorded,
    side: &str,
) -> Result<L::Ref<'a>, Error> {
    let desc = L::DESC;
    if len < desc.size {
        return Err(Error::new(
            ERR_TOO_SMALL,
            format!("layout {} needs {} bytes, the buffer has {len}", desc.name, desc.size),
        ));
    }
    if (ptr as usize) % desc.align != 0 {
        return Err(Error::new(
            ERR_MISALIGNED,
            format!("layout {} needs {}-byte alignment, the buffer is at {ptr:p}", desc.name, desc.align),
        ));
    }
    match record() {
        Recorded::Same => {}
        Recorded::Closed => {
            return Err(Error::new(ERR_CLOSED, format!("the buffer is closed; no new {} view", desc.name)))
        }
        Recorded::Other(theirs) => {
            let ours = desc.canonical();
            return Err(Error::new(
                ERR_LAYOUT_DRIFT,
                format!("{}; regenerate the views", describe_drift(&ours, &theirs, side)),
            ));
        }
    }
    Ok(L::make(ptr))
}

/// Raw bytes of a region. [`read`](Bytes::read) and [`write`](Bytes::write) copy through relaxed
/// atomic words, so they are sound when the other side follows the region contract; their result is
/// meaningful only in a phase where the other side does not write those bytes.
#[derive(Clone, Copy)]
pub struct Bytes<'a> {
    ptr: *mut u8,
    len: usize,
    _region: PhantomData<&'a ()>,
}

impl Bytes<'_> {
    pub fn len(&self) -> usize {
        self.len
    }

    pub fn is_empty(&self) -> bool {
        self.len == 0
    }

    pub fn as_ptr(&self) -> *mut u8 {
        self.ptr
    }

    fn range(&self, offset: usize, count: usize) -> Result<(), Error> {
        match offset.checked_add(count) {
            Some(end) if end <= self.len => Ok(()),
            _ => Err(Error::new(ERR_RANGE, format!("{count} bytes at {offset} pass the buffer's end ({})", self.len))),
        }
    }

    /// Copies `out.len()` bytes from `offset` into `out`.
    pub fn read(&self, offset: usize, out: &mut [u8]) -> Result<(), Error> {
        self.range(offset, out.len())?;
        // SAFETY: in range; every access to the region is atomic.
        unsafe { copy_atomic(self.ptr.add(offset), out.as_mut_ptr(), out.len(), true) };
        Ok(())
    }

    /// Copies `data` to `offset`.
    pub fn write(&self, offset: usize, data: &[u8]) -> Result<(), Error> {
        self.range(offset, data.len())?;
        // SAFETY: in range; every access to the region is atomic; `data` is only read.
        unsafe { copy_atomic(self.ptr.add(offset), data.as_ptr() as *mut u8, data.len(), false) };
        Ok(())
    }

    /// The bytes as a slice, at full speed.
    ///
    /// # Safety
    /// No other side writes the region while the slice lives (an exclusive phase), and Rust does
    /// not write it through a view or [`Bytes::write`] meanwhile.
    pub unsafe fn as_slice(&self) -> &[u8] {
        if self.len == 0 {
            return &[];
        }
        std::slice::from_raw_parts(self.ptr, self.len)
    }

    /// The bytes as a mutable slice, at full speed.
    ///
    /// # Safety
    /// No other side reads or writes the region while the slice lives, and nothing in Rust does
    /// either except through this slice.
    #[allow(clippy::mut_from_ref)]
    pub unsafe fn as_mut_slice(&self) -> &mut [u8] {
        if self.len == 0 {
            return &mut [];
        }
        std::slice::from_raw_parts_mut(self.ptr, self.len)
    }
}

/// Copies between the region (`region`) and Rust memory (`local`), touching the region only through
/// relaxed atomics: bytes up to 8-byte alignment, then words, then bytes.
unsafe fn copy_atomic(region: *mut u8, local: *mut u8, count: usize, from_region: bool) {
    let mut i = 0;
    while i < count && (region as usize + i) % 8 != 0 {
        byte(region.add(i), local.add(i), from_region);
        i += 1;
    }
    while i + 8 <= count {
        let word = AtomicU64::from_ptr(region.add(i).cast());
        if from_region {
            local.add(i).cast::<[u8; 8]>().write_unaligned(word.load(Ordering::Relaxed).to_le_bytes());
        } else {
            word.store(u64::from_le_bytes(local.add(i).cast::<[u8; 8]>().read_unaligned()), Ordering::Relaxed);
        }
        i += 8;
    }
    while i < count {
        byte(region.add(i), local.add(i), from_region);
        i += 1;
    }
}

#[inline(always)]
unsafe fn byte(region: *mut u8, local: *mut u8, from_region: bool) {
    let atomic = AtomicU8::from_ptr(region);
    if from_region {
        local.write(atomic.load(Ordering::Relaxed));
    } else {
        atomic.store(local.read(), Ordering::Relaxed);
    }
}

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
            .ok_or_else(|| Error::new("ERR_REX_OUT_OF_MEMORY", format!("{len} bytes")))?;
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

/// A region bound once to layout `L`: the checks ran in [`Bound::new`], so [`Bound::view`] is free
/// (no call, no allocation). What a long-lived owner such as a frame loop keeps.
pub struct Bound<R: Region, L: Layout> {
    region: R,
    _layout: PhantomData<L>,
}

impl<R: Region, L: Layout> Bound<R, L> {
    pub fn new(region: R) -> Result<Self, Error> {
        region.view::<L>()?;
        Ok(Bound { region, _layout: PhantomData })
    }

    /// The view; it borrows the bound region, so it cannot outlive it.
    #[inline(always)]
    pub fn view(&self) -> L::Ref<'_> {
        // SAFETY: `new` checked size, alignment and layout; the region outlives the borrow.
        unsafe { L::make(self.region.as_ptr()) }
    }

    pub fn region(&self) -> &R {
        &self.region
    }

    pub fn into_region(self) -> R {
        self.region
    }
}
