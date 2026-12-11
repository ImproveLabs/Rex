package rex.test

import java.io.File

/**
 * The Rex manifests of this app: the merge of what the compiler plugin wrote for each compilation that declares
 * `@RexModule` classes (`rexManifestOutput`). Nothing here creates a module or reads one at run time. The Rust
 * bindings are generated from these checked-in manifests by rex-codegen, in the test kit's build script
 * (`rust/rex-android-testkit/build.rs`).
 */
object GenerateBindings {
  const val MANIFEST = "android/rex-test/manifest/rex-test.scan-exports.json"

  /** The Android library's (`rex-android-extra`, android.* bodies): from its own compilation's manifest. */
  const val ANDROID_MANIFEST = "android/rex-android-extra/manifest/rex-android-extra.scan-exports.json"

  /** The Android library's manifest file, when the build compiled it (`rex.androidManifest`). */
  fun androidManifestFile(): File? = System.getProperty("rex.androidManifest")?.let(::File)

  /** The compilations' manifests in one: modules by name, each record, enum and union once. */
  @Suppress("UNCHECKED_CAST")
  fun merge(manifests: List<File>): String {
    val parsed = manifests.map { Json.parse(it.readText()) as Map<String, Any?> }
    fun all(key: String) = parsed
      .flatMap { (it["exports"] as Map<String, Any?>)[key] as List<Map<String, Any?>> }
      .distinctBy { it["file"] }
      .sortedBy { it["file"] as String }
    val merged = linkedMapOf(
      "schemaVersion" to 13,
      "producer" to "rex (expo-modules-v2 compiler plugin), merged",
      "platform" to "android",
      "exports" to linkedMapOf(
        "modules" to all("modules"),
        "records" to all("records"),
        "enums" to all("enums"),
        "unions" to all("unions"),
      ),
    )
    return Json.write(merged) + "\n"
  }

  /** The manifests the build passes in `rex.manifests`, path-separated. */
  fun manifestFiles(): List<File> =
    System.getProperty("rex.manifests").orEmpty().split(File.pathSeparator).filter(String::isNotEmpty).map(::File)

  /** `./gradlew :rex-test:mergeRexManifests`: writes the merged manifests under the repository root. */
  @JvmStatic
  fun main(args: Array<String>) {
    val root = File(args.first())
    File(root, MANIFEST).apply { parentFile.mkdirs() }.writeText(merge(manifestFiles()))
    androidManifestFile()?.let { file ->
      File(root, ANDROID_MANIFEST).apply { parentFile.mkdirs() }.writeText(merge(listOf(file)))
    }
  }
}
