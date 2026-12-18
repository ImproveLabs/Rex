//! The rex-js-tests fixture, compiled unchanged and exported through Rex's Node-API host.
#[path = "../../rex-js-tests/src/bench.rs"]
mod bench;
#[path = "../../rexc-codegen/tests/fixtures/crates/rex-lifetimes-fixture/src/rex.rs"]
mod downloads;
#[path = "../../rex-js-tests/src/lifetimes.rs"]
mod lifetimes;
#[path = "../../rex-js-tests/src/registration.rs"]
mod registration;
#[path = "../../rex-js-tests/src/rex.rs"]
mod rex;
#[path = "../../rex-js-tests/src/round_trips.rs"]
mod round_trips;
#[path = "../../rex-js-tests/src/throughput.rs"]
mod throughput;

mod addon;
