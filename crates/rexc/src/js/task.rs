use super::{abi::Owned, target::Target};
use super::{Call, JsError, ToJs, Value};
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
        self.spawn_fallible(future)
    }

    #[doc(hidden)]
    pub fn spawn_fallible<T, E, F>(self, future: F) -> Result<Value<'a>>
    where
        T: ToJs + Send + 'static,
        E: JsError + Send + 'static,
        F: Future<Output = std::result::Result<T, E>> + Send + 'static,
    {
        let (abort, registration) = AbortHandle::new_pair();
        let ptr = unsafe { (self.api.start)(self.raw, Owned::new(Cancel(abort))) };
        if let Some(target) = Target::new(self, ptr) {
            super::executor::spawn(Box::pin(async move {
                let result =
                    AssertUnwindSafe(async move { Abortable::new(future, registration).await }).catch_unwind().await;
                match result {
                    Ok(Ok(output)) => {
                        target.send(0, move |call| match output {
                            Ok(value) => value.to_js(call),
                            Err(error) => error.raise(call),
                        });
                    }
                    Ok(Err(_)) => {}
                    Err(panic) => {
                        let message = crate::panic_message(&*panic);
                        super::target::contained(|| drop(panic));
                        target.send(0, move |_| Err(Error::new("ERR_REXC_PANIC", message)));
                    }
                }
            }));
        }
        ().to_js(self)
    }
}
