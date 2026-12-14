/// The backend this build calls: `"apple"`, `"android"` or `"web"`.
pub const BACKEND: &str = if cfg!(target_arch = "wasm32") {
    "web"
} else if cfg!(all(target_vendor = "apple", not(feature = "jvm"))) {
    "apple"
} else {
    "android"
};
