/// __MODULE__, declared here and implemented in Kotlin and Swift. Run `rexc generate` after changing it.
#[rexc::module(kotlin = "__KOTLIN_PACKAGE__.__MODULE__Module", swift = "__MODULE__", web = "__MODULE__Platform")]
pub trait __MODULE__ {
    fn hello(&self, name: &str) -> String;
}
