package rex.test

import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import org.junit.jupiter.api.Assumptions.assumeTrue

/**
 * The checked-in manifests are exactly what the compiler plugin wrote for the module classes. Rust no longer binds
 * from them (the test kit calls the modules rex-android-mocks declares with `#[rex::module]`); they remain inputs of
 * rex-codegen's manifest-generator tests and rex-counter until the S5 sweep removes that generator. No module is
 * created: the manifest is a compile-time output.
 */
class GeneratedBindingsTest {
  private val root = File(System.getProperty("rex.root"))

  @Test
  fun `the checked-in manifest is current`() {
    val files = GenerateBindings.manifestFiles()
    assertTrue(files.size >= 2 && files.all(File::isFile), "the compiler plugin wrote no manifest: $files")
    val manifest = GenerateBindings.merge(files)
    if (System.getenv("REX_REGENERATE") == "1") File(root, GenerateBindings.MANIFEST).writeText(manifest)
    assertEquals(File(root, GenerateBindings.MANIFEST).readText(), manifest)
  }

  /**
   * A module in an Android library whose bodies use android.* classes: it cannot be created on this
   * JVM, and need not be. Its manifest is the library's compile output. Runs without -PskipReact.
   */
  @Test
  fun `the Android library's manifest is current`() {
    val file = GenerateBindings.androidManifestFile()
    assumeTrue(file != null, "built with -PskipReact: the Android library was not compiled")
    assertTrue(file!!.isFile, "the compiler plugin wrote no manifest for rex-android-extra: $file")
    val manifest = GenerateBindings.merge(listOf(file))
    if (System.getenv("REX_REGENERATE") == "1") {
      File(root, GenerateBindings.ANDROID_MANIFEST).apply { parentFile.mkdirs() }.writeText(manifest)
    }
    assertTrue("\"jsName\": \"Uptime\"" in manifest, manifest)
    assertEquals(File(root, GenerateBindings.ANDROID_MANIFEST).readText(), manifest)
  }
}
