/// The backend this build calls: `"apple"` or `"android"`.
pub const BACKEND: &str = if cfg!(all(target_vendor = "apple", not(feature = "jvm"))) { "apple" } else { "android" };
