use super::abi::{Invoke, Span, VERSION};

#[repr(C)]
pub struct Member {
    name: Span,
    arity: u32,
    flags: u32,
    invoke: Invoke,
}

// All strings and slices come from static storage and are read-only.
unsafe impl Sync for Member {}
impl Member {
    /// # Safety
    /// `invoke` must obey rex_js.h and return only a handle from the supplied call, or null.
    pub const unsafe fn new(name: &'static str, arity: u32, invoke: Invoke) -> Self {
        Self { name: Span::new(name), arity, flags: 0, invoke }
    }

    pub const fn asynchronous(mut self) -> Self {
        self.flags |= 1;
        self
    }

    pub const fn getter(mut self) -> Self {
        self.flags |= 2;
        self
    }
}

#[repr(C)]
pub struct Module {
    size: u32,
    version: u32,
    name: Span,
    fingerprint: extern "C" fn() -> u64,
    members: *const Member,
    count: usize,
}

unsafe impl Sync for Module {}
impl Module {
    pub const fn new(name: &'static str, fingerprint: extern "C" fn() -> u64, members: &'static [Member]) -> Self {
        Self {
            size: std::mem::size_of::<Self>() as u32,
            version: VERSION,
            name: Span::new(name),
            fingerprint,
            members: members.as_ptr(),
            count: members.len(),
        }
    }

    pub fn name(&self) -> &'static str {
        // SAFETY: new only accepts a static str.
        unsafe { std::str::from_utf8_unchecked(std::slice::from_raw_parts(self.name.data, self.name.len)) }
    }
}
