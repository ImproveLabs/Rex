// Rexc's Gradle build: Expo's Modules API v2 for Android with Rexc's changes, generated into
// repos.gen/expo-modules-v2-android by `vpx _patch-repos` (packages/dev/improve/rexc/configs/patching), and Rexc's own
// projects (packages/dev/improve/rexc/android). Upstream's settings and root build script run as they are: its root is
// the root project, and its projects are found under it.

val upstream = file("repos.gen/expo-modules-v2-android")
check(upstream.resolve("settings.gradle.kts").isFile) {
  "$upstream is missing. Run `git submodule update --init` and `vp install`, which generates it."
}
rootProject.projectDir = upstream

apply(from = upstream.resolve("settings.gradle.kts"))

// Gradle looks for the default version catalog next to this file, so it is pointed at upstream's.
dependencyResolutionManagement.versionCatalogs.named("libs") {
  from(files(upstream.resolve("gradle/libs.versions.toml")))
}

// Rexc's projects, kept out of upstream's tree.
val rexc = file("packages/dev/improve/rexc/android")
fun includeRexc(name: String) {
  include(name)
  project(":$name").projectDir = rexc.resolve(name)
}
if (!providers.gradleProperty("skipReact").isPresent) {
  // Rexc on Android: a library with an android.* module, and the instrumentation test app.
  includeRexc("rexc-android-extra")
  includeRexc("rexc-device")
}
// The spike's tests, and a module in a project of its own for the auto-registration test.
includeRexc("rexc-test")
includeRexc("rexc-test-extra")
