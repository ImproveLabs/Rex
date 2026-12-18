mod platform_fields;
use platform_fields::{Batch, Change, Event, Handles};

pub struct Events;
#[rexc::module]
impl Events {
    pub fn submit(event: Event) {
        let _ = event;
    }

    pub fn submit_batch(batch: Batch) {
        let _ = batch;
    }
}

#[rexc::listener]
pub trait Updates: Send + Sync {
    fn changed(&self, change: &Change);
}

pub struct Session;
#[rexc::object]
impl Session {
    pub fn handles(&self) -> Handles {
        unreachable!()
    }
}

#[derive(rexc::ErrorCodes)]
pub enum ExportError {
    #[rexc(code = "ERR_ACTIVITY")]
    Gone { activity: rexc::ActivityId },
}

pub struct Activities;
#[rexc::module]
impl Activities {
    pub fn activity() -> Result<(), ExportError> {
        Err(ExportError::Gone { activity: rexc::ActivityId(1) })
    }
}
