use std::sync::{Mutex, OnceLock};

pub(crate) fn rust_ticks() -> &'static Mutex<Vec<i32>> {
    static STORE: OnceLock<Mutex<Vec<i32>>> = OnceLock::new();
    STORE.get_or_init(|| Mutex::new(Vec::new()))
}

pub(crate) fn tick_subscription() -> &'static Mutex<Option<rexc::web::Subscription>> {
    static STORE: OnceLock<Mutex<Option<rexc::web::Subscription>>> = OnceLock::new();
    STORE.get_or_init(|| Mutex::new(None))
}