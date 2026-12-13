/// Greets people, from Kotlin on Android and Swift on Apple platforms.
#[rex::module(kotlin = "dev.rexfixture.greeter.GreeterModule", swift = "Greeter")]
pub trait Greeter {
    fn greet(&self, name: &str) -> String;
}
