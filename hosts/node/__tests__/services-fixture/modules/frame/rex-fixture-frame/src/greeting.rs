use rex_fixture_scene::Greeting;

/// Frame's greeting, which the scene calls as `rex::service::<dyn Greeting>()`.
#[derive(Default)]
pub struct FrameGreeting;

#[rex::provide]
impl Greeting for FrameGreeting {
    fn greet(&self, name: &str) -> String {
        format!("Hello from frame, {name}{}", rex_fixture_scene::punctuation())
    }
}
