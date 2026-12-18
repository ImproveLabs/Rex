use super::abi::{Api, Handle, Raw, Span, VERSION};
use super::{FromJs, Value};
use crate::{Error, Result};
use std::marker::PhantomData;
use std::panic::{catch_unwind, AssertUnwindSafe};

/// The invariant lifetime is fresh for each invocation, even when a getter re-enters Rust.
#[derive(Clone, Copy)]
pub struct Call<'a> {
    pub(super) raw: Raw,
    pub(super) api: &'a Api,
    scope: PhantomData<fn(&'a ()) -> &'a ()>,
}

impl<'a> Call<'a> {
    #[inline]
    pub fn argument<T: FromJs>(self, index: usize, name: &str) -> Result<T> {
        let value = self.value(unsafe { (self.api.argument)(self.raw, index) })?;
        T::from_js(value).map_err(|mut error| {
            error.message = format!("argument '{name}': {}", error.message);
            error
        })
    }

    pub fn object(self) -> Result<Value<'a>> {
        self.value(unsafe { (self.api.make_object)(self.raw) })
    }

    #[doc(hidden)]
    pub fn raise(self, code: &str, message: &str, fields: Option<Value<'a>>) -> Result<Value<'a>> {
        unsafe {
            (self.api.raise)(
                self.raw,
                Span::new(code),
                Span::new(message),
                fields.map_or(std::ptr::null(), |v| v.handle),
            );
        }
        Err(host_error())
    }

    #[inline]
    pub(super) fn value(self, handle: Handle) -> Result<Value<'a>> {
        if handle.is_null() {
            Err(host_error())
        } else {
            Ok(Value { call: self, handle })
        }
    }
}

#[cold]
pub(super) fn host_error() -> Error {
    Error::new("ERR_REXC_JS", "JavaScript value operation failed")
}

/// Run a generated trampoline. Exceptions raised by the host stay there until Rust returns.
///
/// # Safety
/// The pointers must be a live rexc_js.h table and its matching call for this invocation.
#[inline]
pub unsafe fn invoke(api: *const Api, raw: Raw, f: impl for<'a> FnOnce(Call<'a>) -> Result<Value<'a>>) -> Handle {
    if (*api).size < std::mem::size_of::<Api>() as u32 || (*api).version != VERSION {
        return std::ptr::null();
    }
    let api = &*api;
    let error = match catch_unwind(AssertUnwindSafe(|| f(Call { raw, api, scope: PhantomData }).map(|v| v.handle))) {
        Ok(Ok(value)) => return value,
        Ok(Err(error)) => error,
        Err(payload) => {
            let message = crate::panic_message(&*payload);
            // A custom panic payload can itself panic in Drop.
            if let Err(second) = catch_unwind(AssertUnwindSafe(|| drop(payload))) {
                std::mem::forget(second);
            }
            Error::new("ERR_REXC_PANIC", message)
        }
    };
    (api.raise)(raw, Span::new(&error.code), Span::new(&error.message), std::ptr::null());
    std::ptr::null()
}

/// A declared failure that can be thrown into a JavaScript call.
#[doc(hidden)]
pub trait JsError {
    fn visit_errors(_: &mut super::Dependencies) {}

    fn raise(self, call: Call<'_>) -> Result<Value<'_>>;
}

impl JsError for Error {
    fn raise(self, _: Call<'_>) -> Result<Value<'_>> {
        Err(self)
    }
}
