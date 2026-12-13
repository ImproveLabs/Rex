use rex::{RexBuffer, SharedRef};

#[derive(Debug, PartialEq, rex::Record)]
pub struct Event {
    pub activity: rex::ActivityId,
}

#[derive(Debug, PartialEq, rex::Union)]
pub enum Change {
    Presented { activity: rex::ActivityId },
    Event(Event),
}

#[derive(rex::Record)]
pub struct Handles {
    pub buffer: RexBuffer,
    pub reference: SharedRef,
}

#[derive(rex::Record)]
pub struct Batch {
    pub events: Vec<Option<Event>>,
}
