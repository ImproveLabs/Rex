use crate::{Colliding, HostProbe};
use std::sync::OnceLock;

static REGISTERED: OnceLock<Result<(), String>> = OnceLock::new();

#[no_mangle]
pub extern "C" fn rexc_test_register() -> bool {
    REGISTERED
        .get_or_init(|| {
            rexc::js::register(&[&rexc_counter::RustCounter::REXC_JS, &HostProbe::REXC_JS, &Colliding::REXC_JS])
                .map_err(|error| error.to_string())
        })
        .is_ok()
}
