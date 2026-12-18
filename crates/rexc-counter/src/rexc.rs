use crate::rust_counter::{CounterError, RustCounter};

/// Adds two numbers, on the platform.
#[rexc::module(kotlin = "rexc.test.AdderModule", swift = "Adder")]
pub trait Adder {
    /// The sum of `a` and `b`, wrapping on overflow.
    fn add(&self, a: i32, b: i32) -> i32;

    /// Callable from JavaScript only; Rust has no caller API for it.
    #[rexc(js)]
    fn bump_from_js(&self);

    /// Callable from Rust only; TypeScript and JavaScript's registry omit it.
    #[rexc(rs)]
    fn bump_from_rust(&self, by: i32) -> i32;

    /// Rust-only event; JavaScript cannot subscribe.
    #[rexc(event, rs)]
    fn rust_tick(by: i32);

    /// JavaScript-only event; Rust cannot subscribe.
    #[rexc(event, js)]
    fn js_tick(value: i32);
}

#[rexc::module]
impl RustCounter {
    /// Advances a counter by the supplied step, defaulting to one.
    pub fn next_value(current: i32, step: Option<i32>) -> Result<i32, CounterError> {
        crate::rust_counter::next_value(current, step)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use rexc::ErrorCodes;

    #[test]
    fn audience_splits_js_and_rs_members_and_events() {
        let names: Vec<&str> = Adder::signatures().iter().map(|s| s.name.as_ref()).collect();
        assert!(names.contains(&"add"));
        assert!(names.contains(&"bumpFromRust"));
        assert!(!names.contains(&"bumpFromJs"));
        let event_names: Vec<&str> = Adder::signatures()
            .iter()
            .filter(|s| matches!(s.kind, rexc::wire::Kind::Event))
            .map(|s| s.name.as_ref())
            .collect();
        assert_eq!(event_names, ["rustTick"]);
    }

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
