// Rex: a module in a Gradle project of its own. Nothing lists it anywhere: Expo's discovery hint,
// emitted by the compiler plugin, is all that makes Rex (and JavaScript) find it.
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
        "../../rust/rex-android-mocks/generated/kotlin/rex/extra",
        "../../rust/rex-shared-types/generated/kotlin",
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

// Rex: the compile-time manifest of this compilation's @RexModule classes.
tasks.named<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>("compileKotlin") {
  val output = layout.buildDirectory.file("rex/rex-test-extra.rex.json")
  compilerOptions.freeCompilerArgs.addAll("-P", "plugin:io.github.expo.modules.v2.compiler:rexManifestOutput=${output.get().asFile.path}")
  outputs.file(output)
}
