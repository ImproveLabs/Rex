//! The generated API of a Kotlin module exists on every backend: it calls Kotlin through Rex's host on the Android
//! backend (`rex::kotlin_native!`), and a `<Module>Mock` with the `mock` feature or where Kotlin can't run
//! (`rex::kotlin_mock!`). `rust/rex-android-mocks` compiles and runs what this generates; this checks its shape.

const REX_TEST: &str = include_str!("../../../android/rex-test/manifest/rex-test.scan-exports.json");
const EXTRA: &str = include_str!("../../../android/rex-android-extra/manifest/rex-android-extra.scan-exports.json");

#[test]
fn a_kotlin_module_is_generated_for_every_backend_with_its_mock() {
    let generated = rex_codegen::generate(&[REX_TEST]).unwrap();
    // The module and its types are not gated to the Android backend; their binding is.
    for expected in [
        "\n/// Module `RexTest`: Kotlin `rex.test.RexTestModule`.\npub struct RexTest {\n",
        ")]\npub struct Tick {\n",
        "\nrex::kotlin_native! {\n    #[doc(hidden)]\n    pub struct RexTestInner {\n        module: rex::android::Module,\n",
        "\nrex::kotlin_mock! {\n    /// `RexTest` as a test implements it (`RexTest::mock`): a member it leaves out fails with `ERR_REX_NOT_MOCKED`.\n    #[allow(unused_variables)]\n    pub trait RexTestMock: Send + Sync + 'static {\n",
        // A property's setter is a mock method too.
        "        /// Sets property `counter`.\n        fn set_counter(&self, value: i32) -> rex::Result<()> {\n            Err(rex::mock::not_mocked(RexTest::NAME, \"counter\"))\n        }\n",
        // A closure parameter, as the real method takes it.
        "        fn twice(&self, f: &rex::Closure<(i32,), i32>, x: i32) -> rex::Result<i32> {\n",
        "            static MODULE: rex::mock::Instance<RexTest> = rex::mock::Instance::new();\n",
        // `emitTick` is a member, so the event `tick`'s sender is `emit_tick_event`.
        "        pub fn emit_tick_event(&self, payload: Tick) {\n            self.inner.event_tick.emit(payload);\n        }\n",
        // Each body: the native call, or the mock's.
        "        rex::kotlin_native! {\n            return rex::android::Call::new(&self.inner.f_add).int(a).int(b).invoke().map(|outcome| outcome.int());\n        }\n        rex::kotlin_mock! {\n            let mock = self.inner.mock.get(Self::NAME, \"add\")?;\n            return mock.add(a, b);\n        }\n",
        "        rex::kotlin_mock! {\n            return Ok(self.inner.event_tick.subscribe(handler));\n        }\n",
        // `bind_all` binds Kotlin modules on the Android backend only.
        "    rex::on_android! { RexTest::try_get()?; }\n",
    ] {
        assert!(generated.contains(expected), "missing:\n{expected}\n---\n{generated}");
    }
    assert!(!generated.contains("\nrex::on_android! {\n    /// Module"), "{generated}");

    // Activity ids are `rex::ActivityId`, which exists on every backend.
    let extra = rex_codegen::generate(&[EXTRA]).unwrap();
    assert!(extra.contains("pub fn describe(&self, activity: rex::ActivityId) -> rex::Result<String> {"), "{extra}");
    assert!(!extra.contains("rex::android::ActivityId"), "{extra}");
}
