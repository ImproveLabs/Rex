//! The identity of an Android activity and its lifecycle, on every backend: Kotlin modules take and return it, so
//! logic that keeps per-activity state, and the mocks its tests install, name it on any host, and follow the
//! activities with [`on_activity`]. Only Android has real activities; under mocks a test reports them.

use crate::codec::{Decode, Encode, Reader, Writer};
use crate::{Result, Subscription};

/// The id Rexc gives an Android activity until it is destroyed (Kotlin `dev.improve.rexc.ActivityId`), as a typed
/// handle: a module's per-activity calls take it, and fail with [`crate::ErrorKind::ActivityGone`] once the activity
/// is gone. It is also `rexc::android::ActivityId`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub struct ActivityId(pub i32);

impl Encode for ActivityId {
    fn encode(&self, out: &mut Writer) {
        self.0.encode(out);
    }
}

impl Decode for ActivityId {
    fn decode(input: &mut Reader<'_>) -> Result<Self> {
        Ok(ActivityId(i32::decode(input)?))
    }
}

/// An activity created or destroyed ([`on_activity`]). It is also `rexc::android::ActivityChange`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum ActivityChange {
    Created(ActivityId),
    Destroyed(ActivityId),
}

/// Calls `listener` when an activity is created or destroyed: the lifecycle that `perActivity` state in Kotlin modules
/// follows, for Rust state kept per activity. One shape on every backend; dropping the subscription unsubscribes. The
/// activities alive now are reported `Created` first, before this returns, then each change, an activity's `Created`
/// before its `Destroyed`.
///
/// - On Android, the activities Android runs, reported on the thread it runs lifecycle callbacks on (the main thread).
///   A panic in `listener` is caught and dropped. Fails when librexc-core is not loaded.
/// - Under mocks (the `mock` feature) and on the Apple backend, which has no activities: those a test reports with
///   `rexc::mock::activity`, on the thread that reports them.
pub fn on_activity(listener: impl Fn(ActivityChange) + Send + Sync + 'static) -> Result<Subscription> {
    #[cfg(any(
        feature = "mock",
        target_arch = "wasm32",
        all(target_vendor = "apple", not(feature = "jvm"))
    ))]
    return crate::mock::on_activity(listener);
    #[cfg(not(any(
        feature = "mock",
        target_arch = "wasm32",
        all(target_vendor = "apple", not(feature = "jvm"))
    )))]
    return crate::android::on_activity(listener);
}
