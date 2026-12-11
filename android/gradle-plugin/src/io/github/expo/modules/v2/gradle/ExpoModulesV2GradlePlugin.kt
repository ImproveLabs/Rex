package io.github.expo.modules.v2.gradle

import org.gradle.api.Project
import org.gradle.api.provider.Provider
import org.jetbrains.kotlin.gradle.plugin.KotlinCompilation
import org.jetbrains.kotlin.gradle.plugin.KotlinCompilerPluginSupportPlugin
import org.jetbrains.kotlin.gradle.plugin.SubpluginArtifact
import org.jetbrains.kotlin.gradle.plugin.SubpluginOption
import org.jetbrains.kotlin.gradle.plugin.getKotlinPluginVersion
import org.jetbrains.kotlin.gradle.tasks.KotlinCompile

@Suppress("unused") // Used via reflection.
class ExpoModulesV2GradlePlugin : KotlinCompilerPluginSupportPlugin {
  private lateinit var project: Project
  private lateinit var typegen: Typegen

  override fun apply(target: Project) {
    project = target
    val extension = target.extensions.create("expoModulesV2", ExpoModulesV2GradleExtension::class.java)
    typegen = Typegen(target, extension.typegen).apply { registerTask() }
  }

  override fun isApplicable(kotlinCompilation: KotlinCompilation<*>): Boolean = true

  override fun getCompilerPluginId(): String = BuildConfig.KOTLIN_PLUGIN_ID

  // A compiler plugin is bound to the exact compiler it was built against, so one compiler-plugin
  // artifact is published per supported Kotlin release, versioned `<compiler-plugin>-<kotlin>`.
  // Resolving by the project's own Kotlin version keeps the consumer's `plugins {}` block
  // Kotlin-agnostic; a Kotlin release with no build fails resolution with the missing coordinates.
  override fun getPluginArtifact(): SubpluginArtifact = SubpluginArtifact(
    groupId = BuildConfig.KOTLIN_PLUGIN_GROUP,
    artifactId = BuildConfig.KOTLIN_PLUGIN_NAME,
    version = "${BuildConfig.KOTLIN_PLUGIN_VERSION}-${project.getKotlinPluginVersion()}",
  )

  override fun applyToCompilation(
    kotlinCompilation: KotlinCompilation<*>,
  ): Provider<List<SubpluginOption>> {
    val project = kotlinCompilation.target.project

    kotlinCompilation
      .compileTaskProvider
      .configure { task ->
        // This plugin generates a nested *classifier*, which incremental compilation's caches cannot
        // track: a downstream file that only sees `@Record` never learns the codec changed.
        (task as? KotlinCompile)?.incremental = false
      }

    // Mapped from the extension's property, so it does not capture the Project - KGP serializes this
    // provider into the compile task's inputs, and a Project reference breaks the configuration cache.
    val extension = project
      .extensions
      .getByType(ExpoModulesV2GradleExtension::class.java)

    val packageOptions = extension
      .packageName
      .map { packageName -> listOf(SubpluginOption(key = PACKAGE_NAME_OPTION, value = packageName)) }
      .orElse(emptyList())
    // Rex: the compile-time manifest of the Rex members (`build/generated/expo-modules-v2/rex/<compile task>/rex.json`).
    // A Rust crate's build script turns it into the crate's bindings with rex-codegen (rust/rex-codegen), the one
    // generator for Apple and Android.
    val taskName = kotlinCompilation.compileKotlinTaskName
    val rexDir = project.layout.buildDirectory.dir("generated/expo-modules-v2/rex/$taskName")
    val rexOptions = extension.rexManifest.zip(rexDir) { enabled, dir ->
      if (enabled && !kotlinCompilation.name.contains("test", ignoreCase = true)) {
        listOf(SubpluginOption(key = REX_MANIFEST_OPTION, value = dir.file("rex.json").asFile.path))
      } else {
        emptyList()
      }
    }
    return packageOptions.zip(typegen.optionsFor(kotlinCompilation)) { a, b -> a + b }.zip(rexOptions) { a, b -> a + b }
  }

  private companion object {
    // MUST stay in sync with `ExpoModulesV2CommandLineProcessor.PACKAGE_NAME_OPTION`.
    const val PACKAGE_NAME_OPTION = "packageName"
    const val REX_MANIFEST_OPTION = "rexManifestOutput"
  }
}
