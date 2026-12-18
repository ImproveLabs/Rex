use rexc_dependency_fixture::{Progress, Watch, WatchGroup};
use std::sync::Arc;

/// Streams of updates.
pub struct Streams;

#[rexc::module]
impl Streams {
    /// Watches a stream, reporting each change through `listener`.
    pub fn watch(listener: Box<dyn Progress>) -> Watch {
        let _ = listener;
        Watch
    }

    /// Waits for the next change, reporting it through `listener`.
    pub async fn settle(listener: Arc<dyn Progress>) -> u64 {
        let _ = listener;
        0
    }

    /// Opens the watch named `id`.
    pub fn open(id: u32) -> Arc<Watch> {
        let _ = id;
        unimplemented!()
    }

    /// Cancels a watch.
    pub fn cancel(watch: &Watch) {}

    /// Groups watches.
    pub fn group(items: Vec<Arc<Watch>>) -> WatchGroup {
        WatchGroup { items }
    }

    /// Bundles a watch under a label.
    pub fn bundle(label: &str, watch: Arc<Watch>) -> Arc<Bundle> {
        let _ = (label, watch);
        unimplemented!()
    }
}

/// A watch with a label.
pub struct Bundle;

#[rexc::object]
impl Bundle {
    /// Adds a watch to the bundle.
    pub fn add(&self, watch: Arc<Watch>) {}

    /// The first watch of the bundle.
    pub fn first(&self) -> Option<Arc<Watch>> {
        None
    }

    /// Reports the bundle's changes through `listener`.
    pub fn listen(&self, listener: Box<dyn Progress>) {}
}
