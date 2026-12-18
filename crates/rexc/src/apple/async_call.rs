use std::ffi::c_void;
use std::future::Future;
use std::marker::PhantomData;
use std::pin::Pin;
use std::sync::{Arc, Mutex};
use std::task::{Context, Poll, Waker};

use super::rexc_core::{rexc_apple_task_cancel, rexc_apple_task_release};
use super::status::{error_from_status, REXC_OK};
use crate::codec::Decode;
use crate::{Error, Result};

// MARK: - Async calls

pub(super) struct Shared<R> {
    state: Mutex<State<R>>,
    /// Reads the result's bytes: a platform object's or a buffer's reference is adopted then, inside the completion.
    decode: fn(&[u8]) -> Result<R>,
}

impl<R> Shared<R> {
    pub(super) fn new(decode: fn(&[u8]) -> Result<R>) -> Arc<Self> {
        Arc::new(Shared { state: Mutex::new(State { result: None, waker: None }), decode })
    }
}

struct State<R> {
    result: Option<Result<R>>,
    waker: Option<Waker>,
}

/// Swift completed the call. The result is decoded here, so what it gives (a platform object's retain, a buffer's
/// reference) is adopted at once: a result nobody awaits is dropped like any value and leaks nothing.
pub(super) extern "C" fn complete<R>(context: *mut c_void, status: i32, ptr: *const u8, len: usize) {
    let shared = unsafe { Arc::from_raw(context as *const Shared<R>) };
    let bytes: &[u8] = if ptr.is_null() { &[] } else { unsafe { std::slice::from_raw_parts(ptr, len) } };
    let result = if status == REXC_OK { (shared.decode)(bytes) } else { Err(error_from_status(status, bytes)) };
    let waker = {
        let mut state = shared.state.lock().unwrap();
        state.result = Some(result);
        state.waker.take()
    };
    if let Some(waker) = waker {
        waker.wake();
    }
}

/// The future of an async Swift member. Dropping it before it completes cancels the Swift task.
pub struct AsyncCall<R> {
    pub(super) shared: Arc<Shared<R>>,
    /// The Swift task, or null when the arguments didn't decode and nothing started.
    pub(super) handle: *mut c_void,
    /// A call that Rust answers (a mock's): its future, polled in place of the Swift task's result.
    pub(super) local: Option<crate::BoxFuture<R>>,
    /// Ends the Swift task (`call_async`'s): kept with the call, so only a build that calls Swift references Swift's
    /// symbols.
    pub(super) end_task: Option<fn(*mut c_void, bool)>,
    pub(super) _result: PhantomData<fn() -> R>,
}

impl<R: Send + 'static> AsyncCall<R> {
    /// A call that Rust answers with `future`, such as a mock module's.
    pub fn from_future(future: impl Future<Output = Result<R>> + Send + 'static) -> AsyncCall<R> {
        let shared = Shared::new(|_| Err(Error::new("ERR_REXC_UNREACHABLE", "a call Rust answers has no Swift result")));
        AsyncCall {
            shared,
            handle: std::ptr::null_mut(),
            local: Some(Box::pin(future)),
            end_task: None,
            _result: PhantomData,
        }
    }

    /// A call that has already finished with `result`.
    pub fn ready(result: Result<R>) -> AsyncCall<R> {
        Self::from_future(std::future::ready(result))
    }
}

unsafe impl<R: Send> Send for AsyncCall<R> {}

impl<R: Decode> Future for AsyncCall<R> {
    type Output = Result<R>;

    fn poll(self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<Self::Output> {
        let this = self.get_mut();
        if let Some(local) = this.local.as_mut() {
            return local.as_mut().poll(cx);
        }
        let mut state = this.shared.state.lock().unwrap();
        match state.result.take() {
            Some(result) => Poll::Ready(result),
            None => {
                state.waker = Some(cx.waker().clone());
                Poll::Pending
            }
        }
    }
}

impl<R> AsyncCall<R> {
    /// True once Swift has completed the call.
    pub fn is_complete(&self) -> bool {
        self.shared.state.lock().unwrap().result.is_some()
    }
}

impl<R> Drop for AsyncCall<R> {
    fn drop(&mut self) {
        let Some(end_task) = self.end_task else { return };
        if self.handle.is_null() {
            return;
        }
        let finished = self.shared.state.lock().unwrap().result.is_some();
        end_task(self.handle, finished);
    }
}

/// Cancels a Swift task unless it `finished`, then releases it.
pub(super) fn end_task(handle: *mut c_void, finished: bool) {
    unsafe {
        if !finished {
            rexc_apple_task_cancel(handle);
        }
        rexc_apple_task_release(handle);
    }
}
