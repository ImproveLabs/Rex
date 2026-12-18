use rexc_fixture_scene::Greeting;

/// Frame's greeting, which the scene calls as `rexc::service::<dyn Greeting>()`.
#[derive(Default)]
pub struct FrameGreeting;

#[rexc::provide]
impl Greeting for FrameGreeting {
    fn greet(&self, name: &str) -> String {
        format!("Hello from frame, {name}{}", rexc_fixture_scene::punctuation())
    }
}
