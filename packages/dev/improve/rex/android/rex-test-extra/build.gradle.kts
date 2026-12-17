// Rex: modules in a Gradle project of their own. rex-test starts them from the registration list rex-codegen
// generates for `rex.extra`, and checks that Expo's discovery hint, emitted by the compiler plugin, finds the same.
plugins {
  alias(libs.plugins.kotlin.jvm)
}

sourceSets {
  // The rex.extra Specs rex-codegen generates from rex-android-mocks' declarations, and the shared types it
  // generates from rex-shared-types'.
  main {
    java.setSrcDirs(
      listOf(
        "src/main/kotlin",
        layout.settingsDirectory.dir("crates/rex-android-mocks/generated/android/kotlin/rex/extra"),
        layout.settingsDirectory.dir("crates/rex-shared-types/generated/android/kotlin"),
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
  compilerOptions.freeCompilerArgs.addAll("-P", "plugin:io.github.expo.modules.v2.compiler:packageName=rex-test-extra")
}
