/// A counter calculation available directly to Rust and through expo.modules.RustCounter.
pub struct RustCounter;

#[derive(rexc::ErrorCodes)]
pub enum CounterError {
    /// The result would overflow a signed 32-bit counter.
    #[rexc(code = "ERR_COUNTER_OVERFLOW")]
    Overflow { current: i32, step: i32 },
}

pub(crate) fn next_value(current: i32, step: Option<i32>) -> Result<i32, CounterError> {
    let step = step.unwrap_or(1);
    current.checked_add(step).ok_or(CounterError::Overflow { current, step })
}
