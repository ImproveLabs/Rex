/// Runs after the scene's hook: frame depends on the scene.
#[rex::start]
pub fn start() {
    rex_fixture_scene::record("frame");
}
