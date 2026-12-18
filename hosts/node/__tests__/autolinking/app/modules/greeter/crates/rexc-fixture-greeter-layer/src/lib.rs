//! Extra native library shipped beside the main greeter module (Android jniLibs).

#[no_mangle]
pub extern "C" fn rexc_fixture_greeter_layer_marker() -> u8 {
    7
}