// Rexc: modules in a Gradle project of their own. rexc-test starts them from the registration list rexc-codegen
// generates for `rexc.extra`, and checks that Expo's discovery hint, emitted by the compiler plugin, finds the same.
plugins {
  alias(libs.plugins.kotlin.jvm)
}

sourceSets {
  // The rexc.extra Specs rexc-codegen generates from rexc-android-mocks' declarations, and the shared types it
  // generates from rexc-shared-types'.
  main {
    java.setSrcDirs(
      listOf(
        "src/main/kotlin",
        layout.settingsDirectory.dir("crates/rexc-android-mocks/generated/android/kotlin/rexc/extra"),
        layout.settingsDirectory.dir("crates/rexc-shared-types/generated/android/kotlin"),
      ),
    )
  }
}

dependencies {
  implementation(project(":api"))
}

configurations
  .matching { it.name.startsWith("kotlinCompilerPluginClasspath") }
  .configureEach { dependencies.add(project.dependencies.create(project(":compiler-plugin"))) }

tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>().configureEach {
  incremental = false
  compilerOptions.javaParameters.set(true)
  compilerOptions.freeCompilerArgs.addAll("-P", "plugin:io.github.expo.modules.v2.compiler:packageName=rexc-test-extra")
}
