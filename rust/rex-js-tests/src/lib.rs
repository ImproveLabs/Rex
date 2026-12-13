#[cfg(feature = "allocation-check")]
mod allocations;
mod bench;
#[path = "../../rex-codegen/tests/fixtures/rust-lifetimes/src/rex.rs"]
mod downloads;
mod lifetimes;
mod registration;
mod rex;
mod round_trips;
mod throughput;
