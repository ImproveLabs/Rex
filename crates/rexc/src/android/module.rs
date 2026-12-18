use std::ffi::c_void;
use std::sync::Arc;

use super::host::cstring;
use super::sys::{rexc_api, rexc_function, rexc_module};
use crate::codec::{Decode, Reader};
use crate::{Error, Result};

pub(super) struct ModuleInner {
    pub(super) api: &'static rexc_api,
    pub(super) raw: *mut rexc_module,
}

unsafe impl Send for ModuleInner {}
unsafe impl Sync for ModuleInner {}

impl Drop for ModuleInner {
    fn drop(&mut self) {
        unsafe { (self.api.module_release)(self.raw) }
    }
}

/// One module instance, as Rexc created it. Cheap to clone.
#[derive(Clone)]
pub struct Module {
    pub(super) inner: Arc<ModuleInner>,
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
    /// it and the Kotlin module fails here, with ERR_REXC_DRIFT naming the member.
    pub fn bind(&self, kind: Kind, name: &str, signature: &str) -> Result<Function> {
        let api = self.inner.api;
        let name = cstring(name);
        // A RexcBuffer result (`...)X#...`) carries a global reference that an unread Outcome must release.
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
    pub(super) api: &'static rexc_api,
    pub(super) raw: *const rexc_function,
    pub(super) buffer_result: bool,
    pub(super) ref_result: bool,
    _module: Arc<ModuleInner>,
}

unsafe impl Send for Function {}
unsafe impl Sync for Function {}
