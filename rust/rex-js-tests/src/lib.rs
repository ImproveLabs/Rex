#[cfg(feature = "allocation-check")]
mod allocations;
mod bench;
#[path = "../../rex-codegen/tests/fixtures/rust-lifetimes/src/declared.rs"]
mod downloads;
mod lifetimes;
mod registration;
mod round_trips;
mod throughput;
