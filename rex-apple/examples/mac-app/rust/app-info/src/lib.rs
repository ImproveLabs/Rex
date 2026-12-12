//! The module the Mac example's executable target implements (`Sources/MacApp/AppInfo.swift`). A crate of its own
//! because a Spec lands in the Swift target that implements it, one output directory per crate.

/// What the app says about itself.
#[rex::module(swift = "AppInfo")]
pub trait AppInfo {
    fn name(&self) -> String;
    fn double(&self, value: i64) -> i64;
}
