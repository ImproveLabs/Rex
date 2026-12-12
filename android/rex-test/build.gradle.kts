// Rex: the spike's tests. Modules written once against Expo's API, called from Rust through
// librex-core with no JavaScript in the process, and from JavaScript (Hermes) on the same instances.
plugins {
  alias(libs.plugins.kotlin.jvm)
}

sourceSets {
  // The rex.test Specs, types and closure types rex-codegen generates from rex-android-mocks' declarations.
  main { java.setSrcDirs(listOf("src/main/kotlin", "../../rust/rex-android-mocks/generated/kotlin/rex/test")) }
  test { java.setSrcDirs(listOf("src/test/kotlin", "src/sharedTest/kotlin")) }
}

dependencies {
  implementation(project(":api"))
  // A module in another Gradle project, found by discovery alone (the auto-registration test).
  implementation(project(":rex-test-extra"))
  testImplementation(project(":test-support"))
  testImplementation(libs.kotlin.test.junit5)
}

val rustDir = rootProject.layout.projectDirectory.dir("../rust")
val rustTarget = rustDir.dir("rex-android-testkit/target")
val sharedLibrarySuffix = if (System.getProperty("os.name").startsWith("Mac")) ".dylib" else ".so"
val testkit = rustTarget.file("release/librex_android_testkit$sharedLibrarySuffix")

// The Rex manifests the compiler plugin writes: this project's and rex-test-extra's main compilations.
val rexManifest = layout.buildDirectory.file("rex/rex-test.rex.json")
val rexManifests = listOf(rexManifest, project(":rex-test-extra").layout.buildDirectory.file("rex/rex-test-extra.rex.json"))
val rexManifestsPath = rexManifests.joinToString(File.pathSeparator) { it.get().asFile.path }
// The Android library's (android.* bodies): compiled only when :react is configured (no -PskipReact).
val withAndroid = !providers.gradleProperty("skipReact").isPresent
val androidManifest = rootProject.layout.projectDirectory.file("rex-android-extra/build/rex/rex-android-extra.rex.json")


// The Rust side: the rex crate (Android backend) and the test kit cdylib the JVM tests load.
val cargoBuild by tasks.registering(Exec::class) {
  workingDir = rustDir.dir("rex-android-testkit").asFile
  commandLine("cargo", "build", "--release", "--offline")
  environment("CARGO_TARGET_DIR", rustTarget.asFile.path)
  // The checked-in bindings must be what rex-codegen makes of the checked-in manifests (REX_REGENERATE=1 rewrites them).
  environment("REX_CHECK", if (System.getenv("REX_REGENERATE") == "1") "0" else "1")
  inputs.dir(rustDir.dir("rex/src"))
  inputs.dir(rustDir.dir("rex-codegen/src"))
  inputs.dir(rustDir.dir("rex-android-testkit"))
  inputs.dir(rustDir.dir("rex-buffer"))
  inputs.dir(rustDir.dir("rex-shared-types/src"))
  outputs.file(testkit)
}

val cargoTest by tasks.registering(Exec::class) {
  // The rex crate's own tests, on its Android backend (`jvm`: the Android backend on this host).
  workingDir = rustDir.dir("rex").asFile
  commandLine("cargo", "test", "--release", "--offline", "--features", "jvm")
  environment("CARGO_TARGET_DIR", rustTarget.asFile.path)
}

val nativeLibsDirs = listOf(
  project(":api").layout.buildDirectory.dir("native-libs"),
  project(":api").layout.buildDirectory.dir("hermes-env-libs"),
  project(":test-support").layout.buildDirectory.dir("native-libs"),
)
val nativeLibsPath = nativeLibsDirs.joinToString(File.pathSeparator) { it.get().asFile.path }

tasks.named<Test>("test") {
  useJUnitPlatform()
  dependsOn(":api:unpackHermesEnvLibs", ":api:copyNativeLibs", ":test-support:copyNativeLibs", cargoBuild, cargoTest)
  systemProperty("java.library.path", nativeLibsPath)
  systemProperty("rex.testkit", testkit.asFile.path)
  systemProperty("rex.root", rootProject.layout.projectDirectory.dir("..").asFile.path)
  systemProperty("rex.manifests", rexManifestsPath)
  dependsOn(":rex-test-extra:compileKotlin")
  if (withAndroid) {
    dependsOn(":rex-android-extra:compileDebugKotlin")
    systemProperty("rex.androidManifest", androidManifest.asFile.path)
  }
  environment("REX_REGENERATE", System.getenv("REX_REGENERATE") ?: "")
  // One JVM per test class: what a process loads (JSI or not) is part of what is tested.
  forkEvery = 1
  maxHeapSize = "512m"
  testLogging { events("passed", "failed"); showStandardStreams = true; exceptionFormat = org.gradle.api.tasks.testing.logging.TestExceptionFormat.FULL }
  inputs.files(nativeLibsDirs).withPropertyName("nativeLibs").withPathSensitivity(PathSensitivity.RELATIVE)
  inputs.file(testkit).withPropertyName("testkit")
  outputs.upToDateWhen { false }
}

configurations
  .matching { it.name.startsWith("kotlinCompilerPluginClasspath") }
  .configureEach { dependencies.add(project.dependencies.create(project(":compiler-plugin"))) }

tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>().configureEach {
  incremental = false
  compilerOptions.javaParameters.set(true)
  compilerOptions.freeCompilerArgs.addAll("-P", "plugin:io.github.expo.modules.v2.compiler:packageName=rex-test")
}

// Merges those manifests into the checked-in ones, which the test kit's build script generates its Rust bindings from.
val mergeRexManifests by tasks.registering(JavaExec::class) {
  dependsOn(":api:copyNativeLibs")
  classpath = sourceSets["main"].runtimeClasspath
  mainClass.set("rex.test.GenerateBindings")
  dependsOn("compileKotlin", ":rex-test-extra:compileKotlin")
  systemProperty("rex.manifests", rexManifestsPath)
  if (withAndroid) {
    dependsOn(":rex-android-extra:compileDebugKotlin")
    systemProperty("rex.androidManifest", androidManifest.asFile.path)
  }
  args(rootProject.layout.projectDirectory.dir("..").asFile.path)
  systemProperty("java.library.path", nativeLibsPath)
}

// The compiler plugin's own report (Expo's feat/typegen POC), for comparison with the Rex manifest.
tasks.named<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>("compileKotlin") {
  compilerOptions.freeCompilerArgs.addAll(
    "-P", "plugin:io.github.expo.modules.v2.compiler:typegenOutput=${layout.buildDirectory.file("typegen/exports.json").get().asFile.path}",
    "-P", "plugin:io.github.expo.modules.v2.compiler:rexManifestOutput=${rexManifest.get().asFile.path}",
  )
  outputs.file(rexManifest)
}
