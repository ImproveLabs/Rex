import org.jetbrains.kotlin.gradle.dsl.JvmTarget

// An Android library with Rexc modules: one that uses android.* types (so it can't be created on a
// desktop JVM) and, compiled again for Android, rexc-test-extra's ClipboardModule.
plugins {
  alias(libs.plugins.android.library)
  id("org.jetbrains.kotlin.android")
}

val rustDir = layout.settingsDirectory.dir("crates")

android {
  namespace = "dev.improve.rexc.extra"
  compileSdk = 36
  defaultConfig { minSdk = 24 }
  compileOptions {
    sourceCompatibility = JavaVersion.VERSION_11
    targetCompatibility = JavaVersion.VERSION_11
  }
  sourceSets {
    named("main") {
      kotlin.directories += layout.projectDirectory.dir("../rexc-test-extra/src/main/kotlin").asFile.path
      // rexc-codegen's Specs for both (from rexc-android-mocks), and the shared types (from rexc-shared-types).
      kotlin.directories += rustDir.dir("rexc-android-mocks/generated/android/kotlin/rexc/extra").asFile.path
      kotlin.directories += rustDir.dir("rexc-android-mocks/generated/android/kotlin/dev/improve/rexc/extra").asFile.path
      kotlin.directories += rustDir.dir("rexc-shared-types/generated/android/kotlin").asFile.path
    }
  }
}

kotlin {
  jvmToolchain(17)
  compilerOptions { jvmTarget = JvmTarget.JVM_11 }
}

dependencies {
  api(project(":react"))
  // React Native's types, for a member that reads reactContext (ActivityServices.reactPackage); the app has it from :react.
  compileOnly(libs.react.android)
}

configurations
  .matching { it.name.startsWith("kotlinCompilerPluginClasspath") }
  .configureEach { dependencies.add(project.dependencies.create(project(":compiler-plugin"))) }

tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>().configureEach {
  incremental = false
  compilerOptions.javaParameters.set(true)
  compilerOptions.freeCompilerArgs.addAll("-P", "plugin:io.github.expo.modules.v2.compiler:packageName=rexc-android-extra")
}
