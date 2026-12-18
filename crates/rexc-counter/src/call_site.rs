use crate::Adder;

/// `Adder.add(1, 2)` on whichever platform this is built for.
pub fn sum() -> rexc::Result<i32> {
    Adder::try_get()?.add(1, 2)
}
