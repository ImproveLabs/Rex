/// A counter calculation available directly to Rust and through expo.modules.RustCounter.
pub struct RustCounter;

#[derive(rex::ErrorCodes)]
pub enum CounterError {
    /// The result would overflow a signed 32-bit counter.
    #[rex(code = "ERR_COUNTER_OVERFLOW")]
    Overflow { current: i32, step: i32 },
}

#[rex::module]
impl RustCounter {
    /// Advances a counter by the supplied step, defaulting to one.
    pub fn next_value(current: i32, step: Option<i32>) -> Result<i32, CounterError> {
        let step = step.unwrap_or(1);
        current.checked_add(step).ok_or(CounterError::Overflow { current, step })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use rex::ErrorCodes;

    #[test]
    fn works_without_a_runtime() {
        assert_eq!(RustCounter::next_value(8, None).ok(), Some(9));
        let error = RustCounter::next_value(i32::MAX, Some(2)).unwrap_err();
        assert_eq!(error.code(), "ERR_COUNTER_OVERFLOW");
        assert!(matches!(
            CounterError::of(&error.into_error()),
            Some(CounterError::Overflow { current: i32::MAX, step: 2 })
        ));
    }
}
