use super::{abi::Owned, target::Target};
use super::{Call, ToJs, Value};
use crate::{Error, Result};
use futures_util::{
    future::{AbortHandle, Abortable},
    FutureExt,
};
use std::{future::Future, panic::AssertUnwindSafe};

struct Cancel(AbortHandle);
impl Drop for Cancel {
    fn drop(&mut self) {
        self.0.abort()
    }
}

impl<'a> Call<'a> {
    pub fn spawn<T, F>(self, future: F) -> Result<Value<'a>>
    where
        T: ToJs + Send + 'static,
        F: Future<Output = Result<T>> + Send + 'static,
    {
        let (abort, registration) = AbortHandle::new_pair();
        let ptr = unsafe { (self.api.start)(self.raw, Owned::new(Cancel(abort))) };
        if let Some(target) = Target::new(self, ptr) {
            super::executor::spawn(Box::pin(async move {
                let result =
                    AssertUnwindSafe(async move { Abortable::new(future, registration).await }).catch_unwind().await;
                let output = match result {
                    Ok(Ok(value)) => value,
                    Ok(Err(_)) => return,
                    Err(panic) => {
                        let message = crate::panic_message(&*panic);
                        super::target::contained(|| drop(panic));
                        Err(Error::new("ERR_REX_PANIC", message))
                    }
                };
                target.send(0, move |call| output?.to_js(call));
            }));
        }
        ().to_js(self)
    }
}
