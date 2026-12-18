//! Runs the services fixture's generated `start()` outside JavaScript, as an app's own native library would: on this
//! machine (Rexc's Apple backend on a Mac) and, cross-compiled, on an Android device (`devices.ts`).
//!
//! There is no JavaScript here, so registering the scene's JavaScript module has nothing to register with: on Apple
//! the stub below stands in for the C++ bridge's registry, and on Android, where Rexc looks for that registry in
//! `libexpo-modules-v2.so`, registration fails and `start()` returns false. The services are installed and the start
//! hooks run either way.

fn main() {
    let started = rexc_autolink::start();
    println!("start: {started}");
    println!("hello: {}", rexc_fixture_scene::Scene::hello("Rexc"));
    println!("started: {}", rexc_fixture_scene::started().join(", "));
}

/// The C++ bridge's registry of JavaScript modules, which an Apple app links: everything is registered.
#[cfg(target_vendor = "apple")]
#[no_mangle]
extern "C" fn rexc_js_register(_modules: *const *const std::ffi::c_void, count: usize) -> usize {
    count
}
