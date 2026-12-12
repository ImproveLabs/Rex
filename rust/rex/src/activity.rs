//! The identity of an Android activity, on every backend: Kotlin modules take and return it, so logic that keeps
//! per-activity state, and the mocks its tests install, name it on any host. Only the Android backend has
//! activities to follow ([`crate::android::on_activity`]).

use crate::codec::{Decode, Encode, Reader, Writer};
use crate::Result;

/// The id Rex gives an Android activity until it is destroyed (Kotlin `dev.improve.rex.ActivityId`), as a typed
/// handle: a module's per-activity calls take it, and fail with [`crate::ErrorKind::ActivityGone`] once the activity
/// is gone. It is also `rex::android::ActivityId`.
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

/// An activity created or destroyed (`rex::android::on_activity`). It is also `rex::android::ActivityChange`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum ActivityChange {
    Created(ActivityId),
    Destroyed(ActivityId),
}
