//! The Node host's test modules, declared in Rust: every type, convention, error and event path of the Node half.
//! Nothing calls them from Rust; `rexc-codegen generate` writes their Swift Specs into `fixture/Sources/RexcNodeFixture`.

mod rexc;
pub use rexc::*;
