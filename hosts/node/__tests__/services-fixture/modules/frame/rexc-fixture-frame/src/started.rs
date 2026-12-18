/// Runs after the scene's hook: frame depends on the scene.
#[rexc::start]
pub fn start() {
    rexc_fixture_scene::record("frame");
}
