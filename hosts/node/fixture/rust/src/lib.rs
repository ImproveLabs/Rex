//! The Node host's test modules, declared in Rust: every type, convention, error and event path of the Node half.
//! Nothing calls them from Rust; `rex-codegen generate` writes their Swift Specs into `fixture/Sources/RexNodeFixture`.

mod declared;
pub use declared::*;
