/// `Box<P>` as `Box<dyn Trait>`, for any `P` that implements the service trait. `#[rex::service]` implements it for
/// `dyn Trait`, so Rex can take a provider or a fake of any type without naming the trait.
#[doc(hidden)]
pub trait Coerce<P> {
    fn coerce(provider: Box<P>) -> Box<Self>;
}

/// A value that can stand in for the service `T`: any type that implements its trait (`rex::mock::service`).
#[diagnostic::on_unimplemented(
    message = "`{Self}` does not implement the service trait of `{T}`",
    label = "a fake of this service implements its trait"
)]
pub trait Fake<T: ?Sized> {
    /// The value, leaked for the rest of the process so that the reference [`rex::service`](crate::service) returned
    /// stays valid.
    fn leak(self) -> &'static T;
}

impl<T: ?Sized + Coerce<P> + 'static, P> Fake<T> for P {
    fn leak(self) -> &'static T {
        Box::leak(T::coerce(Box::new(self)))
    }
}

/// A type the link crate can construct and keep for the process as a service's provider (`#[rex::provide]` checks it).
#[doc(hidden)]
#[diagnostic::on_unimplemented(
    message = "the provider `{Self}` does not implement `Default`",
    label = "Rex constructs a provider once, with `Default::default()`",
    note = "derive or implement `Default` for it"
)]
pub trait Provider: Default + 'static {}

impl<T: Default + 'static> Provider for T {}
