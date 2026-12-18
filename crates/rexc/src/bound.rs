/// What a generated `Module::get()` and `try_get()` return, with one shape on every backend, mocks included: a handle
/// that dereferences to the module, so `Adder::get().add(1, 2)` and `describe(&adder)` (for a `fn describe(adder:
/// &Adder)`) read the same, and lint-clean, everywhere.
///
/// Underneath, on Apple it is the module bound once for the process (a `&'static` reference, which costs nothing to
/// clone); on Android it is the module bound to the current host, which a host change replaces (an `Arc`: holding it
/// keeps calling the host it was bound to).
pub struct Bound<T: 'static> {
    #[cfg(all(target_vendor = "apple", not(feature = "jvm")))]
    inner: &'static T,
    #[cfg(not(all(target_vendor = "apple", not(feature = "jvm"))))]
    inner: std::sync::Arc<T>,
}

#[cfg(all(target_vendor = "apple", not(feature = "jvm")))]
impl<T: 'static> From<&'static T> for Bound<T> {
    fn from(inner: &'static T) -> Self {
        Bound { inner }
    }
}

#[cfg(not(all(target_vendor = "apple", not(feature = "jvm"))))]
impl<T: 'static> From<std::sync::Arc<T>> for Bound<T> {
    fn from(inner: std::sync::Arc<T>) -> Self {
        Bound { inner }
    }
}

impl<T: 'static> std::ops::Deref for Bound<T> {
    type Target = T;

    fn deref(&self) -> &T {
        &self.inner
    }
}

impl<T: 'static> AsRef<T> for Bound<T> {
    fn as_ref(&self) -> &T {
        &self.inner
    }
}

impl<T: 'static> std::borrow::Borrow<T> for Bound<T> {
    fn borrow(&self) -> &T {
        &self.inner
    }
}

impl<T: 'static> Clone for Bound<T> {
    #[cfg(all(target_vendor = "apple", not(feature = "jvm")))]
    fn clone(&self) -> Self {
        Bound { inner: self.inner }
    }

    #[cfg(not(all(target_vendor = "apple", not(feature = "jvm"))))]
    fn clone(&self) -> Self {
        Bound { inner: std::sync::Arc::clone(&self.inner) }
    }
}

impl<T: std::fmt::Debug + 'static> std::fmt::Debug for Bound<T> {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        std::fmt::Debug::fmt(&**self, f)
    }
}
