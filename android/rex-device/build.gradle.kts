import org.jetbrains.kotlin.gradle.dsl.JvmTarget

// Rex on ART: an app holding the rex-test modules and the Rust test kit (built for
// aarch64-linux-android), with the shared rex-test suites as instrumentation tests.
plugins {
  alias(libs.plugins.android.application)
  id("org.jetbrains.kotlin.android")
}

val rexTest = rootProject.layout.projectDirectory.dir("rex-test")
val rustDir = rootProject.layout.projectDirectory.dir("../rust")
val testkitDir = rustDir.dir("rex-android-testkit")
val rustJniLibs = layout.buildDirectory.dir("rust-jniLibs")
val ndkDir = File(
  System.getenv("ANDROID_HOME") ?: "${System.getProperty("user.home")}/Library/Android/sdk",
  "ndk/27.1.12297006",
)

android {
  namespace = "rex.device"
  compileSdk = 36
  ndkVersion = "27.1.12297006"
  defaultConfig {
    // `-PrexAppId=...`: another package name, so a run never touches an installed rex.device.test.
    applicationId = providers.gradleProperty("rexAppId").getOrElse("rex.device.test")
    // 30: the shared suites use backticked test names with spaces, which need DEX 040.
    minSdk = 30
    targetSdk = 36
    testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    ndk { abiFilters += listOf("arm64-v8a") }
  }
  // Not debuggable: ART restricts JIT for debuggable apps, which would skew the benchmark.
  // Instrumentation needs only the same signing key.
  buildTypes {
    named("debug") { isDebuggable = false }
    // `-PrexBench`: tests run against the release variant, so :react's CMake builds librex-core with
    // Release flags (-O2, LTO). Signed with the debug key; not minified; not debuggable.
    named("release") {
      isDebuggable = false
      isMinifyEnabled = false
      signingConfig = signingConfigs.getByName("debug")
    }
  }
  if (providers.gradleProperty("rexBench").isPresent) {
    testBuildType = "release"
  }
  compileOptions {
    sourceCompatibility = JavaVersion.VERSION_11
    targetCompatibility = JavaVersion.VERSION_11
  }
  sourceSets {
    named("main") {
      kotlin.directories += rexTest.dir("src/main/kotlin").asFile.path
      kotlin.directories += rexTest.dir("src/spec/kotlin").asFile.path
      jniLibs.directories += rustJniLibs.get().asFile.path
    }
    named("androidTest") {
      kotlin.directories += rexTest.dir("src/sharedTest/kotlin").asFile.path
      kotlin.directories += rexTest.dir("src/specTest/kotlin").asFile.path
    }
  }
}

kotlin {
  jvmToolchain(17)
  compilerOptions { jvmTarget = JvmTarget.JVM_11 }
}

dependencies {
  implementation(project(":react"))
  implementation(project(":rex-android-extra"))
  androidTestImplementation(libs.androidx.test.runner)
  androidTestImplementation(libs.androidx.test.junit)
  androidTestImplementation(libs.kotlin.test.junit)
}

configurations
  .matching { it.name.startsWith("kotlinCompilerPluginClasspath") }
  .configureEach { dependencies.add(project.dependencies.create(project(":compiler-plugin"))) }

tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>().configureEach {
  incremental = false
  compilerOptions.javaParameters.set(true)
  compilerOptions.freeCompilerArgs.addAll("-P", "plugin:io.github.expo.modules.v2.compiler:packageName=rex-device")
}

// The Rust test kit for arm64 Android, linked with the NDK's clang.
val cargoBuildAndroid by tasks.registering(Exec::class) {
  workingDir = testkitDir.asFile
  commandLine("cargo", "build", "--release", "--offline", "--target", "aarch64-linux-android")
  environment("CARGO_TARGET_DIR", testkitDir.dir("target").asFile.path)
  environment(
    "CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER",
    File(ndkDir, "toolchains/llvm/prebuilt/darwin-x86_64/bin/aarch64-linux-android24-clang").path,
  )
  inputs.dir(rustDir.dir("rex/src"))
  inputs.dir(rustDir.dir("rex-codegen/src"))
  inputs.dir(testkitDir.dir("src"))
  inputs.dir(rustDir.dir("rex-buffer/src"))
  inputs.dir(rustDir.dir("rex-shared-types/src"))
  outputs.file(testkitDir.file("target/aarch64-linux-android/release/librex_android_testkit.so"))
}

val copyRustLibs by tasks.registering(Copy::class) {
  dependsOn(cargoBuildAndroid)
  from(testkitDir.file("target/aarch64-linux-android/release/librex_android_testkit.so"))
  into(rustJniLibs.map { it.dir("arm64-v8a") })
}

tasks.named("preBuild") { dependsOn(copyRustLibs) }
