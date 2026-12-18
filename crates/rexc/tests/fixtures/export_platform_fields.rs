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

#[derive(rex::ErrorCodes)]
pub enum ExportError {
    #[rex(code = "ERR_ACTIVITY")]
    Gone { activity: rex::ActivityId },
}

pub struct Activities;
#[rex::module]
impl Activities {
    pub fn activity() -> Result<(), ExportError> {
        Err(ExportError::Gone { activity: rex::ActivityId(1) })
    }
}
