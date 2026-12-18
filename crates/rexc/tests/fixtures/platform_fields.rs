use rexc::{RexcBuffer, SharedRef};

#[derive(Debug, PartialEq, rexc::Record)]
pub struct Event {
    pub activity: rexc::ActivityId,
}

#[derive(Debug, PartialEq, rexc::Union)]
pub enum Change {
    Presented { activity: rexc::ActivityId },
    Event(Event),
}

#[derive(rexc::Record)]
pub struct Handles {
    pub buffer: RexcBuffer,
    pub reference: SharedRef,
}

#[derive(rexc::Record)]
pub struct Batch {
    pub events: Vec<Option<Event>>,
}
