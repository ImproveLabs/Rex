/// How the scene greets someone. Frame provides it, and the scene cannot depend on frame.
#[rexc::service]
pub trait Greeting: Send + Sync {
    fn greet(&self, name: &str) -> String;
}

/// What frame takes from the scene: the two crates need each other.
pub fn punctuation() -> &'static str {
    "!"
}
