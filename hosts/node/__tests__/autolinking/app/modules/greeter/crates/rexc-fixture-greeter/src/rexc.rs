/// Greets people, from Kotlin on Android and Swift on Apple platforms.
#[rexc::module(kotlin = "dev.rexcfixture.greeter.GreeterModule", swift = "Greeter")]
pub trait Greeter {
    fn greet(&self, name: &str) -> String;
}
