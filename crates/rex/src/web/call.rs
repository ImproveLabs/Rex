//! Placeholder shared types until web async, buffers and events match the native backends.

use crate::{Error, Result};
use std::future::Future;
use std::pin::Pin;
use std::task::{Context, Poll};

pub struct RexBuffer;
pub struct SharedRef;
pub struct Closure;
pub struct AsyncClosure;
pub struct HeldClosure;
pub struct HeldAsyncClosure;
pub struct Subscription(Box<dyn FnOnce() + Send>);

impl Subscription {
    pub fn from_fn(callback: impl FnOnce() + Send + 'static) -> Self {
        Subscription(Box::new(callback))
    }
}

pub struct AsyncCall<T> {
    value: Option<Result<T>>,
}

impl<T> AsyncCall<T> {
    pub fn failed(error: Error) -> Self {
        AsyncCall { value: Some(Err(error)) }
    }
}

impl<T: Unpin> Future for AsyncCall<T> {
    type Output = Result<T>;

    fn poll(self: Pin<&mut Self>, _cx: &mut Context<'_>) -> Poll<Self::Output> {
        let this = self.get_mut();
        Poll::Ready(this.value.take().unwrap_or_else(|| {
            Err(Error::new(
                "ERR_REX_UNSUPPORTED_PLATFORM",
                "async platform members are not implemented on web yet",
            ))
        }))
    }
}