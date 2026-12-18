pub struct Clock;

/// Time, implemented in Rust and called from JavaScript.
#[rexc::module(name = "Clock")]
impl Clock {
    /// Milliseconds since the Unix epoch.
    pub fn now_ms() -> f64 {
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|d| d.as_secs_f64() * 1000.0)
            .unwrap_or(0.0)
    }
}
