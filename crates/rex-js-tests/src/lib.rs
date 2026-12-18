#[cfg(feature = "allocation-check")]
mod allocations;
mod bench;
#[path = "../../rexc-codegen/tests/fixtures/crates/rex-lifetimes-fixture/src/rex.rs"]
mod downloads;
mod lifetimes;
mod registration;
mod rex;
mod round_trips;
mod throughput;
