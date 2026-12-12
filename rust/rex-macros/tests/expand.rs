//! A declaration expands to Rust that compiles, keeping the trait without the attributes only the declaration reads.

pub struct Start {
    pub at: i32,
}

#[rex_macros::module(name = "Counter")]
pub trait Counter {
    /// Adds `by`.
    fn add(&self, by: i32) -> i32;
    fn reset(&self, start: &Start);
    #[event]
    fn changed(&self, value: i32);
}

struct Fake;

impl Counter for Fake {
    fn add(&self, by: i32) -> i32 {
        by + 1
    }
    fn reset(&self, start: &Start) {
        let _ = start.at;
    }
    fn changed(&self, _value: i32) {}
}

#[test]
fn the_trait_is_kept() {
    assert_eq!(Fake.add(1), 2);
}
