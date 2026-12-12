//! Mocks of modules, for `cargo test` with no Swift or Kotlin built.
//!
//! With the `mock` feature, the generated API of each module, Swift or Kotlin, calls a Rust implementation of
//! `<Module>Mock` instead of the module, and references no Swift symbol and no JVM, so a crate that calls modules
//! builds and tests on a machine where their platform half was never built. A Kotlin module is its mock also without
//! the feature wherever Kotlin can't run (the Apple backend, such as a development Mac), so code that calls Kotlin
//! modules compiles and tests there as it is.
//!
//! A test installs a mock with `<Module>::mock(...)`; each member it doesn't implement fails with
//! `ERR_REX_NOT_MOCKED`, as does every member of a module with no mock installed. A test sends a module's event with
//! `<Module>::get().emit_<event>(...)`, which runs the Rust listeners as the module would.
//!
//! A mock is per process, like the module it stands for: each file under `tests/` is its own process.

use crate::{Bound, Error, Result, Subscription};
use std::sync::{Arc, Mutex, OnceLock, RwLock};

/// The one instance of a mocked module, as `<Module>::try_get()` returns it on this backend ([`Bound`]).
pub struct Instance<T> {
    #[cfg(all(target_vendor = "apple", not(feature = "jvm")))]
    cell: OnceLock<T>,
    #[cfg(not(all(target_vendor = "apple", not(feature = "jvm"))))]
    cell: OnceLock<Arc<T>>,
}

impl<T> Instance<T> {
    pub const fn new() -> Self {
        Instance { cell: OnceLock::new() }
    }

    /// The instance, made by `make` on first use.
    #[cfg(all(target_vendor = "apple", not(feature = "jvm")))]
    pub fn get(&'static self, make: impl FnOnce() -> T) -> Bound<T> {
        Bound::from(self.cell.get_or_init(make))
    }

    /// The instance, made by `make` on first use.
    #[cfg(not(all(target_vendor = "apple", not(feature = "jvm"))))]
    pub fn get(&'static self, make: impl FnOnce() -> T) -> Bound<T> {
        Bound::from(self.cell.get_or_init(|| Arc::new(make())).clone())
    }
}

impl<T> Default for Instance<T> {
    fn default() -> Self {
        Self::new()
    }
}

/// `ERR_REX_NOT_MOCKED`: a test called a member that its mock doesn't implement, or a module with no mock.
pub fn not_mocked(module: &str, member: &str) -> Error {
    Error::new("ERR_REX_NOT_MOCKED", format!("Rex module '{module}': '{member}' is not mocked"))
}

/// The mock a module answers with: none until a test installs one.
pub struct Slot<M: ?Sized> {
    mock: RwLock<Option<Arc<M>>>,
}

impl<M: ?Sized> Slot<M> {
    pub const fn new() -> Self {
        Slot { mock: RwLock::new(None) }
    }

    /// Installs `mock`, replacing the one before.
    pub fn set(&self, mock: Arc<M>) {
        *self.mock.write().unwrap_or_else(|poisoned| poisoned.into_inner()) = Some(mock);
    }

    /// The installed mock, or `ERR_REX_NOT_MOCKED` naming the module and member.
    pub fn get(&self, module: &str, member: &str) -> Result<Arc<M>> {
        self.mock
            .read()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
            .clone()
            .ok_or_else(|| not_mocked(module, member))
    }
}

impl<M: ?Sized> Default for Slot<M> {
    fn default() -> Self {
        Self::new()
    }
}

type Listener<P> = Arc<dyn Fn(Result<P>) + Send + Sync>;

/// The Rust listeners of one event of a mocked module.
pub struct Listeners<P> {
    shared: Arc<Mutex<(u64, Vec<(u64, Listener<P>)>)>>,
}

impl<P: Clone + Send + 'static> Listeners<P> {
    pub fn new() -> Self {
        Listeners { shared: Arc::new(Mutex::new((0, Vec::new()))) }
    }

    /// Adds a listener; dropping the subscription removes it.
    pub fn subscribe<F: Fn(Result<P>) + Send + Sync + 'static>(&self, listener: F) -> Subscription {
        let token = {
            let mut shared = self.shared.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
            shared.0 += 1;
            let token = shared.0;
            shared.1.push((token, Arc::new(listener)));
            token
        };
        let weak = Arc::downgrade(&self.shared);
        Subscription::from_fn(move || {
            if let Some(shared) = weak.upgrade() {
                shared.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).1.retain(|(t, _)| *t != token);
            }
        })
    }

    /// Runs every listener with `payload`, on this thread, as Swift's send does on its thread.
    pub fn emit(&self, payload: P) {
        let listeners: Vec<Listener<P>> = self
            .shared
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
            .1
            .iter()
            .map(|(_, l)| l.clone())
            .collect();
        for listener in listeners {
            listener(Ok(payload.clone()));
        }
    }

    /// How many listeners there are.
    pub fn count(&self) -> usize {
        self.shared.lock().unwrap_or_else(|poisoned| poisoned.into_inner()).1.len()
    }
}

impl<P: Clone + Send + 'static> Default for Listeners<P> {
    fn default() -> Self {
        Self::new()
    }
}
