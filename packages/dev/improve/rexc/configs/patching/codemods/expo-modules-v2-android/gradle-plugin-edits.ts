/**
 * Rexc's edits to :gradle-plugin: the `expoModulesV2 { typegen { } }` option and its task (`packages/dev/improve/rexc/android/gradle-plugin`).
 */
import type { AnchoredEdits } from "@-/dev.improve.rexc.configs.patching.anchored-edits";

export const GRADLE_PLUGIN_EDITS: AnchoredEdits = {
  "gradle-plugin/build.gradle.kts": [
    {
      kind: "call_expression",
      startsWith: "sourceSets {",
      replacements: [
        {
          from: '    java.setSrcDirs(listOf("src"))\n',
          to:
            "    // Rexc: typegen's task (`packages/dev/improve/rexc/android/gradle-plugin/src`).\n" +
            '    java.setSrcDirs(listOf("src", layout.settingsDirectory.dir("packages/dev/improve/rexc/android/gradle-plugin/src")))\n',
        },
      ],
    },
  ],
  "gradle-plugin/src/io/github/expo/modules/v2/gradle/ExpoModulesV2GradleExtension.kt": [
    {
      replacements: [
        {
          from: "package io.github.expo.modules.v2.gradle\n" + "\n",
          to:
            "package io.github.expo.modules.v2.gradle\n" + "\n" + "import org.gradle.api.Action\n",
        },
      ],
    },
    {
      kind: "class_declaration",
      startsWith:
        "open class ExpoModulesV2GradleExtension @Inject constructor(objectFactory: ObjectFactory) {",
      replacements: [
        {
          from: "  val packageName: Property<String> = objectFactory.property(String::class.java)\n",
          to:
            "  val packageName: Property<String> = objectFactory.property(String::class.java)\n" +
            "\n" +
            "  /** TypeScript type generation for the module's JavaScript surface. */\n" +
            "  val typegen: ExpoModulesV2TypegenOptions =\n" +
            "    objectFactory.newInstance(ExpoModulesV2TypegenOptions::class.java).apply {\n" +
            "      enabled.convention(false)\n" +
            "    }\n" +
            "\n" +
            "  fun typegen(action: Action<ExpoModulesV2TypegenOptions>) = action.execute(typegen)\n" +
            "}\n" +
            "\n" +
            "/**\n" +
            " * ```kotlin\n" +
            " * expoModulesV2 {\n" +
            " *   typegen {\n" +
            " *     enabled = true\n" +
            " *   }\n" +
            " * }\n" +
            " * ```\n" +
            " *\n" +
            " * With typegen on, each of the project's non-test Kotlin compilations writes what it exports to\n" +
            " * JavaScript to `build/generated/expo-modules-v2/typegen/<compile task>/exports.json`, in the format\n" +
            " * of `ExpoModulesMacros scan-exports`. The `expoModulesTypegen` task builds one of them and writes a\n" +
            " * scanner next to them, which `expo-modules generate-types` from `expo-modules-cli` takes in place of\n" +
            " * the Swift one:\n" +
            " *\n" +
            " * ```sh\n" +
            " * ./gradlew :my-module:expoModulesTypegen\n" +
            " * npx expo-modules generate-types --scanner <android build dir>/generated/expo-modules-v2/typegen/scanner\n" +
            " * ```\n" +
            " */\n" +
            "abstract class ExpoModulesV2TypegenOptions {\n" +
            "  /** Whether the compiler plugin writes the surface. Off by default. */\n" +
            "  abstract val enabled: Property<Boolean>\n" +
            "\n" +
            "  /**\n" +
            "   * The compilation the `expoModulesTypegen` task builds and its scanner prints, by compilation or\n" +
            "   * compile task name. By default the one a developer builds anyway: `debug` (or a flavor's\n" +
            "   * `freeDebug`), then `main`, then `release`.\n" +
            "   */\n" +
            "  abstract val compilation: Property<String>\n",
        },
      ],
    },
  ],
  "gradle-plugin/src/io/github/expo/modules/v2/gradle/ExpoModulesV2GradlePlugin.kt": [
    {
      kind: "class_declaration",
      startsWith: '@Suppress("unused") // Used via reflection.',
      replacements: [
        {
          from: "  private lateinit var project: Project\n",
          to:
            "  private lateinit var project: Project\n" +
            "  private lateinit var typegen: Typegen\n",
        },
        {
          from: '    target.extensions.create("expoModulesV2", ExpoModulesV2GradleExtension::class.java)\n',
          to:
            '    val extension = target.extensions.create("expoModulesV2", ExpoModulesV2GradleExtension::class.java)\n' +
            "    typegen = Typegen(target, extension.typegen).apply { registerTask() }\n",
        },
        {
          from: "    return extension\n",
          to: "    val packageOptions = extension\n",
        },
        {
          from: "      .orElse(emptyList())\n",
          to:
            "      .orElse(emptyList())\n" +
            "    return packageOptions.zip(typegen.optionsFor(kotlinCompilation)) { a, b -> a + b }\n",
        },
      ],
    },
  ],
};
