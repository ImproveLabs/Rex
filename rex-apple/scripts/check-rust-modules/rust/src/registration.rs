use crate::{Colliding, HostProbe};
use std::sync::OnceLock;

static REGISTERED: OnceLock<Result<(), String>> = OnceLock::new();

#[no_mangle]
pub extern "C" fn rex_test_register() -> bool {
    REGISTERED
        .get_or_init(|| {
            rex::js::register(&[
                &rex_counter::RustCounter::REX_JS,
                &HostProbe::REX_JS,
                &Colliding::REX_JS,
            ])
            .map_err(|error| error.to_string())
        })
        .is_ok()
}
