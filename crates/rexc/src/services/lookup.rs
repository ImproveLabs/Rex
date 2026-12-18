use super::{Required, Service};
use crate::{Error, Result};

/// The process's provider of the service `T` (`dyn Trait`). Panics with `ERR_REX_NO_SERVICE`, naming the trait, when
/// none is installed: in a checked app only before `rex_autolink::start()`, or in a test that installed no fake
/// (`rex::mock::service`). [`try_service`] returns the error instead.
///
/// ```ignore
/// let room_ready = rex::service::<dyn OpeningScene>().ready();
/// ```
#[track_caller]
pub fn service<T: ?Sized + Required>() -> &'static T {
    match try_service::<T>() {
        Ok(provider) => provider,
        Err(error) => panic!("{error}"),
    }
}

/// The process's provider of the service `T`, or `ERR_REX_NO_SERVICE` naming the trait when none is installed. The only
/// way to reach a service declared `#[rex::service(optional)]`.
pub fn try_service<T: ?Sized + Service>() -> Result<&'static T> {
    let slot = T::slot();
    if let Some(fake) = slot.fakes.get() {
        return Ok(fake);
    }
    slot.provider.get().copied().ok_or_else(|| {
        Error::new(
            "ERR_REX_NO_SERVICE",
            format!(
                "Rex service `{}` has no provider: no linked crate provides it (`#[rex::provide]`), \
                 rex_autolink::start() has not run yet, or a test installed no fake (rex::mock::service)",
                T::NAME
            ),
        )
    })
}

/// Installs `provider` as the process's provider of `T`; the generated link crate calls it once per provider, before
/// anything else in `start()`. A second provider is refused, reported and `false`: `rex` reports two providers when it
/// generates the link crate, so this only happens to a hand-written one.
#[doc(hidden)]
pub fn install<T: ?Sized + Service>(provider: &'static T) -> bool {
    if T::slot().provider.set(provider).is_err() {
        eprintln!("rex: service `{}` has a provider already; the second one is ignored", T::NAME);
        return false;
    }
    true
}
