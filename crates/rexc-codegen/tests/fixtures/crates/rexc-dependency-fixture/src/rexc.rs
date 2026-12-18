use std::sync::Arc;

/// Reports the changes of a watch.
#[rexc::listener]
pub trait Progress: Send + Sync {
    /// The latest byte count.
    fn changed(&self, bytes: u64);
}

/// A watch on a stream.
pub struct Watch;

/// Rust's handle to a watch. JavaScript holds the same object.
#[rexc::object]
impl Watch {
    /// Changes reported so far.
    #[rexc(get)]
    pub fn count(&self) -> u64 {
        0
    }

    pub fn cancel(&self) {}
}

/// Several watches.
#[derive(rexc::Record)]
pub struct WatchGroup {
    pub items: Vec<Arc<Watch>>,
}
