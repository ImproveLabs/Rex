use super::{Fake, Service, Slot};
use crate::mock::Mocked;
use std::sync::atomic::{AtomicUsize, Ordering};

/// How many fakes are installed in the process: [`fake`] reads no lock while there are none.
static FAKES: AtomicUsize = AtomicUsize::new(0);

/// The fake a test installed for the service of `slot`, if any.
pub(super) fn fake<T: ?Sized + 'static>(slot: &Slot<T>) -> Option<&'static T> {
    if FAKES.load(Ordering::Acquire) == 0 {
        return None;
    }
    *slot.mock.read().unwrap_or_else(|poisoned| poisoned.into_inner())
}

/// `rexc::mock::service`.
pub(crate) fn mock_service<T: ?Sized + Service>(fake: impl Fake<T>) -> Mocked {
    let slot = T::slot();
    let fake = fake.leak();
    Mocked::with(move || {
        let previous = std::mem::replace(&mut *slot.mock.write().unwrap_or_else(|poisoned| poisoned.into_inner()), Some(fake));
        FAKES.fetch_add(1, Ordering::AcqRel);
        Box::new(move || {
            *slot.mock.write().unwrap_or_else(|poisoned| poisoned.into_inner()) = previous;
            FAKES.fetch_sub(1, Ordering::AcqRel);
        })
    })
}
