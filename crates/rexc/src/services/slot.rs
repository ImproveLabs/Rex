use super::fakes::Fakes;
use std::sync::OnceLock;

/// A service: `dyn Trait` for a trait with `#[rex::service]`, which implements this. Rust calls it with
/// [`rex::service`](crate::service) or [`rex::try_service`](crate::try_service).
pub trait Service: Send + Sync + 'static {
    /// The trait's path, `crate::module::Trait`, as errors name it.
    const NAME: &'static str;

    /// Where the process's provider is kept.
    #[doc(hidden)]
    fn slot() -> &'static Slot<Self>;
}

/// A service that must have a provider, which [`rex::service`](crate::service) may call: every service but those
/// declared `#[rex::service(optional)]`, which only [`rex::try_service`](crate::try_service) reaches.
pub trait Required: Service {}

/// The provider of one service: set once by the link crate, for the rest of the process.
#[doc(hidden)]
pub struct Slot<T: ?Sized + 'static> {
    pub(super) provider: OnceLock<&'static T>,
    /// What a test installed with `rex::mock::service`, which wins over the provider.
    pub(super) fakes: Fakes<T>,
}

impl<T: ?Sized + 'static> Slot<T> {
    pub const fn new() -> Self {
        Slot { provider: OnceLock::new(), fakes: Fakes::new() }
    }
}

impl<T: ?Sized + 'static> Default for Slot<T> {
    fn default() -> Self {
        Self::new()
    }
}
