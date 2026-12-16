pub struct Scene;

/// The scene, called from JavaScript.
#[rex::module(name = "Scene")]
impl Scene {
    /// Greets `name` with frame's greeting, through the `Greeting` service.
    pub fn hello(name: &str) -> String {
        rex::service::<dyn crate::Greeting>().greet(name)
    }

    /// The start hooks that ran, in order.
    pub fn started() -> Vec<String> {
        crate::started().into_iter().map(str::to_string).collect()
    }
}
