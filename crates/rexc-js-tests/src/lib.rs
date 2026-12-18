#[cfg(feature = "allocation-check")]
mod allocations;
mod bench;
#[path = "../../rexc-codegen/tests/fixtures/crates/rexc-lifetimes-fixture/src/rexc.rs"]
mod downloads;
mod lifetimes;
mod registration;
mod rexc;
mod round_trips;
mod throughput;
