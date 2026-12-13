/// What the app says about itself.
#[rex::module(swift = "AppInfo")]
pub trait AppInfo {
    fn name(&self) -> String;
    fn double(&self, value: i64) -> i64;
}
