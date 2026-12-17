/**
 * Rex's edits to the root build (Rex's group and Maven repository), the version catalog (Rex's version and its test libraries),
 * and :test-support's native build, which links rex-jsi.
 */
import type { AnchoredEdits } from "@-/dev.improve.rex.configs.patching.anchored-edits";

export const BUILD_EDITS: AnchoredEdits = {
  "build.gradle.kts": [
    {
      kind: "call_expression",
      startsWith: "plugins {",
      replacements: [
        {
          from: "  alias(libs.plugins.android.library) apply false\n",
          to:
            "  alias(libs.plugins.android.library) apply false\n" +
            "  alias(libs.plugins.android.application) apply false\n",
        },
      ],
    },
    {
      kind: "call_expression",
      startsWith: "allprojects {",
      replacements: [
        {
          from: '  group = "io.github.expo"\n',
          to:
            "  // Rex publishes its fork of expo-modules-v2 under its own group, with upstream's artifact ids and a\n" +
            "  // `<upstream>-rex.<n>` version (UPSTREAM.md). Upstream's Kotlin packages keep their names; Rex's own code is\n" +
            "  // in `dev.improve.rex`.\n" +
            '  group = "dev.improve.rex"\n',
        },
      ],
    },
    {
      kind: "function_declaration",
      startsWith: "fun Project.configureCentralPublishing() {",
      replacements: [
        {
          from: '  plugins.withId("com.vanniktech.maven.publish") {\n',
          to:
            '  plugins.withId("com.vanniktech.maven.publish") {\n' +
            "    // Rex: a file repository a consuming app resolves the fork from (`-PrexMavenRepo=<dir>`).\n" +
            '    providers.gradleProperty("rexMavenRepo").orNull?.let { dir ->\n' +
            "      extensions.configure<org.gradle.api.publish.PublishingExtension> {\n" +
            '        repositories { maven { name = "rexLocal"; url = uri(dir) } }\n' +
            "      }\n" +
            "    }\n",
        },
      ],
    },
  ],
  "gradle/libs.versions.toml": [
    {
      kind: "table",
      startsWith: "[versions]",
      replacements: [
        {
          from: 'expo-modules-v2 = "0.3.2"\n',
          to: 'expo-modules-v2 = "0.3.2-rex.1"\n',
        },
        {
          from: 'compiler-plugin = "0.3.2"\n',
          to: 'compiler-plugin = "0.3.2-rex.1"\n',
        },
        {
          from: 'junit = "4.13.2"\n',
          to:
            'junit = "4.13.2"\n' +
            "# https://developer.android.com/jetpack/androidx/releases/test\n" +
            'androidx-test-runner = "1.6.2"\n' +
            'androidx-test-junit = "1.2.1"\n',
        },
      ],
    },
    {
      kind: "table",
      startsWith: "[libraries]",
      replacements: [
        {
          from: 'junit = { module = "junit:junit", version.ref = "junit" }\n',
          to:
            'junit = { module = "junit:junit", version.ref = "junit" }\n' +
            'androidx-test-runner = { module = "androidx.test:runner", version.ref = "androidx-test-runner" }\n' +
            'androidx-test-junit = { module = "androidx.test.ext:junit", version.ref = "androidx-test-junit" }\n' +
            'kotlin-test-junit = { group = "org.jetbrains.kotlin", name = "kotlin-test-junit", version.ref = "kotlin" }\n',
        },
      ],
    },
    {
      kind: "table",
      startsWith: "[plugins]",
      replacements: [
        {
          from: 'android-library = { id = "com.android.library", version.ref = "agp" }\n',
          to:
            'android-library = { id = "com.android.library", version.ref = "agp" }\n' +
            'android-application = { id = "com.android.application", version.ref = "agp" }\n',
        },
      ],
    },
  ],
  "test-support/build.gradle.kts": [
    {
      replacements: [
        {
          from: 'val apiNativeLibsDir = project(":api").layout.buildDirectory.dir("native-libs")\n',
          to:
            'val apiNativeLibsDir = project(":api").layout.buildDirectory.dir("native-libs")\n' +
            'val rexJsiDir = layout.settingsDirectory.dir("rex-apple/Sources/rex-jsi")  // Rex\n',
        },
      ],
    },
    {
      kind: "property_declaration",
      startsWith: "val configureNative by tasks.registering(Exec::class) {",
      replacements: [
        {
          from: '    "-DEXPO_API_LIBS_DIR=${apiNativeLibsDir.get().asFile.path}",\n',
          to:
            '    "-DEXPO_API_LIBS_DIR=${apiNativeLibsDir.get().asFile.path}",\n' +
            '    "-DREX_JSI_DIR=${rexJsiDir.asFile.path}",\n',
        },
      ],
    },
  ],
  "test-support/src/main/cpp/CMakeLists.txt": [
    {
      replacements: [
        {
          from:
            '  set(EXPO_API_LIBS_DIR "${CMAKE_CURRENT_LIST_DIR}/../../../../api/build/native-libs")\n' +
            "endif ()\n",
          to:
            '  set(EXPO_API_LIBS_DIR "${CMAKE_CURRENT_LIST_DIR}/../../../../api/build/native-libs")\n' +
            "endif ()\n" +
            "if (NOT DEFINED REX_JSI_DIR)\n" +
            '  if (EXISTS "${EXPO_API_CPP_DIR}/rex-jsi")\n' +
            '    set(REX_JSI_DIR "${EXPO_API_CPP_DIR}/rex-jsi")\n' +
            "  else ()\n" +
            '    set(REX_JSI_DIR "${CMAKE_CURRENT_LIST_DIR}/../../../../../../rex-apple/Sources/rex-jsi")\n' +
            "  endif ()\n" +
            "endif ()\n" +
            'get_filename_component(REX_JSI_INCLUDE_DIR "${REX_JSI_DIR}" DIRECTORY)\n',
        },
        {
          from: "        ${EXPO_API_CPP_DIR}/expo-jsi\n",
          to: "        ${EXPO_API_CPP_DIR}/expo-jsi\n" + '        "${REX_JSI_INCLUDE_DIR}"\n',
        },
      ],
    },
  ],
};
