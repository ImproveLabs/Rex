use std::sync::Arc;

/// Reports the changes of a watch.
#[rex::listener]
pub trait Progress: Send + Sync {
    /// The latest byte count.
    fn changed(&self, bytes: u64);
}

/// A watch on a stream.
pub struct Watch;

/// Rust's handle to a watch. JavaScript holds the same object.
#[rex::object]
impl Watch {
    /// Changes reported so far.
    #[rex(get)]
    pub fn count(&self) -> u64 {
        0
    }

    pub fn cancel(&self) {}
}

/// Several watches.
#[derive(rex::Record)]
pub struct WatchGroup {
    pub items: Vec<Arc<Watch>>,
}
