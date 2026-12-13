mod platform_fields;
use platform_fields::{Batch, Change, Event, Handles};

pub struct Events;
#[rex::module]
impl Events {
    pub fn submit(event: Event) {
        let _ = event;
    }

    pub fn submit_batch(batch: Batch) {
        let _ = batch;
    }
}

#[rex::listener]
pub trait Updates: Send + Sync {
    fn changed(&self, change: &Change);
}

pub struct Session;
#[rex::object]
impl Session {
    pub fn handles(&self) -> Handles {
        unreachable!()
    }
}
