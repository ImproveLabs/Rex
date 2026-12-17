/**
 * Rex's edits to :react, the React Native host: Rex's Android context and activities (`packages/dev/improve/rex/android/react`),
 * librex-core in the AAR and its cpp zip, and Rex's consumer rules.
 */
import type { AnchoredEdits } from "@-/dev.improve.rex.configs.patching.anchored-edits";

export const REACT_EDITS: AnchoredEdits = {
  "react/build.gradle.kts": [
    {
      replacements: [
        {
          from: 'val apiCppDir = rootProject.layout.projectDirectory.dir("api/src/main/cpp")\n',
          to:
            'val apiCppDir = rootProject.layout.projectDirectory.dir("api/src/main/cpp")\n' +
            "// Rex: its own sources for :api and this module are in the Rex checkout around this copy (`packages/dev/improve/rex/android`).\n" +
            'val rexJsiDir = layout.settingsDirectory.dir("rex-apple/Sources/rex-jsi")\n' +
            'val rexApiCppDir = layout.settingsDirectory.dir("packages/dev/improve/rex/android/api/cpp")\n' +
            'val rexKotlinDirs = listOf(layout.settingsDirectory.dir("packages/dev/improve/rex/android/api/kotlin"), layout.settingsDirectory.dir("packages/dev/improve/rex/android/react/kotlin"))\n',
        },
      ],
    },
    {
      kind: "call_expression",
      startsWith: "android {",
      replacements: [
        {
          from: '    consumerProguardFiles("consumer-rules.pro")\n',
          to: '    consumerProguardFiles("consumer-rules.pro", layout.settingsDirectory.file("packages/dev/improve/rex/android/react/consumer-rules.pro"))  // Rex\n',
        },
        {
          from: '          "-DEXPO_API_CPP_DIR=${apiCppDir.asFile.path}",\n',
          to:
            '          "-DEXPO_API_CPP_DIR=${apiCppDir.asFile.path}",\n' +
            '          "-DREX_JSI_DIR=${rexJsiDir.asFile.path}",\n' +
            '          "-DREX_CPP_DIR=${rexApiCppDir.asFile.path}",\n',
        },
        {
          from: '        targets += "expo-modules-v2"\n',
          to: '        targets += listOf("expo-modules-v2", "rex-core")\n',
        },
        {
          from: "      kotlin.directories += apiKotlinDir.asFile.path\n",
          to:
            "      kotlin.directories += apiKotlinDir.asFile.path\n" +
            "      kotlin.directories += rexKotlinDirs.map { it.asFile.path }  // Rex\n",
        },
        {
          from: '        "**/libfbjni.so",\n' + "      )\n",
          to:
            '        "**/libfbjni.so",\n' +
            "      )\n" +
            "      // Rex: a published AAR leaves librex-core out like libexpo-modules-v2: the consumer's\n" +
            "      // expo-modules-core builds both from the cpp zip, and two copies would collide in the APK.\n" +
            '      if (providers.gradleProperty("rexMavenRepo").isPresent) {\n' +
            '        excludes += "**/librex-core.so"\n' +
            "      }\n",
        },
      ],
    },
    {
      kind: "property_declaration",
      startsWith: "val cppSourcesZip by tasks.registering(Zip::class) {",
      replacements: [
        {
          from: '    include("expo-modules-v2/**", "expo-jsi/**")\n' + "  }\n",
          to:
            '    include("expo-modules-v2/**", "expo-jsi/**")\n' +
            "  }\n" +
            "  // Rex: beside upstream's, where the zip's CMakeLists.txt looks for them.\n" +
            "  from(rexApiCppDir) {\n" +
            '    include("rex/**", "kolibri-patches/**")\n' +
            "  }\n" +
            "  from(rexJsiDir) {\n" +
            '    into("rex-jsi")\n' +
            "  }\n",
        },
      ],
    },
  ],
  "react/src/main/cpp/CMakeLists.txt": [
    {
      replacements: [
        {
          from: "add_compile_options($<$<NOT:$<CONFIG:Debug>>:-flto>)\n" + "\n",
          to:
            "add_compile_options($<$<NOT:$<CONFIG:Debug>>:-flto>)\n" +
            "\n" +
            "# JVM unit tests on the host build librex-core through Rex's api/cpp/host/CMakeLists.txt (or\n" +
            "# -DREX_HOST_CORE_ONLY=ON here); this React Native prefab path is for apps with RN only.\n" +
            'option(REX_HOST_CORE_ONLY "Build only librex-core from kolibri sources (see REX.md)" OFF)\n' +
            "if (REX_HOST_CORE_ONLY)\n" +
            "  if (NOT DEFINED REX_CPP_DIR)\n" +
            '    if (EXISTS "${CMAKE_CURRENT_LIST_DIR}/rex/rex_android.h")\n' +
            '      set(REX_CPP_DIR "${CMAKE_CURRENT_LIST_DIR}")\n' +
            "    else ()\n" +
            '      set(REX_CPP_DIR "${CMAKE_CURRENT_LIST_DIR}/../../../../../../packages/dev/improve/rex/android/api/cpp")\n' +
            "    endif ()\n" +
            "  endif ()\n" +
            '  if (EXISTS "${CMAKE_CURRENT_LIST_DIR}/host/rex_host_core.cmake")\n' +
            '    set(_REX_HOST_CORE_CMAKE "${CMAKE_CURRENT_LIST_DIR}/host/rex_host_core.cmake")\n' +
            "  else ()\n" +
            '    set(_REX_HOST_CORE_CMAKE "${REX_CPP_DIR}/host/rex_host_core.cmake")\n' +
            "  endif ()\n" +
            '  include("${_REX_HOST_CORE_CMAKE}")\n' +
            "  return()\n" +
            "endif ()\n" +
            "\n",
        },
        {
          from: "        -DFOLLY_HAVE_XSI_STRERROR_R=1\n" + ")\n" + "\n",
          to:
            "        -DFOLLY_HAVE_XSI_STRERROR_R=1\n" +
            ")\n" +
            "\n" +
            "if (NOT DEFINED REX_JSI_DIR)\n" +
            '  if (EXISTS "${EXPO_API_CPP_DIR}/rex-jsi")\n' +
            '    set(REX_JSI_DIR "${EXPO_API_CPP_DIR}/rex-jsi")\n' +
            "  else ()\n" +
            '    set(REX_JSI_DIR "${CMAKE_CURRENT_LIST_DIR}/../../../../../../rex-apple/Sources/rex-jsi")\n' +
            "  endif ()\n" +
            "endif ()\n" +
            'get_filename_component(REX_JSI_INCLUDE_DIR "${REX_JSI_DIR}" DIRECTORY)\n' +
            "\n",
        },
        {
          from: '        "${EXPO_API_CPP_DIR}/expo-modules-v2/*.cpp"\n',
          to:
            '        "${EXPO_API_CPP_DIR}/expo-modules-v2/*.cpp"\n' +
            '        "${REX_JSI_DIR}/*.cpp"\n',
        },
        {
          from:
            '        "${CMAKE_CURRENT_SOURCE_DIR}/expo-modules-v2-react/*.cpp"\n' + ")\n" + "\n",
          to:
            '        "${CMAKE_CURRENT_SOURCE_DIR}/expo-modules-v2-react/*.cpp"\n' +
            ")\n" +
            "\n" +
            "# --- Rex: librex-core, the JSI-free core (kolibri, the one copy in the process, plus the Rex C ABI) ---\n" +
            "# kolibri-android is a static archive: every .so that linked it would carry its own copy, with its own\n" +
            "# per-thread binary buffer and cached JavaVM. librex-core takes all of it (whole-archive, symbols kept\n" +
            "# exported) and libexpo-modules-v2 links librex-core instead, so the two share one copy.\n" +
            "#\n" +
            "# All of it but env.cpp.o, which Rex replaces (kolibri-patches/kolibri/env.cpp; UPSTREAM.md): kolibri kept each\n" +
            "# thread's JNIEnv forever, and a thread JNA or jni-rs detached and Rex then called on crashed. The archive is copied\n" +
            "# without that member and the replacement compiled in.\n" +
            'set(REX_KOLIBRI_ARCHIVE "${CMAKE_CURRENT_BINARY_DIR}/libkolibri-rex.a")\n' +
            "add_custom_command(\n" +
            '        OUTPUT "${REX_KOLIBRI_ARCHIVE}"\n' +
            '        COMMAND ${CMAKE_COMMAND} -E copy "$<TARGET_FILE:kolibri-android::kolibri>" "${REX_KOLIBRI_ARCHIVE}"\n' +
            '        COMMAND "${CMAKE_AR}" d "${REX_KOLIBRI_ARCHIVE}" env.cpp.o\n' +
            '        DEPENDS "$<TARGET_FILE:kolibri-android::kolibri>"\n' +
            "        VERBATIM\n" +
            ")\n" +
            'add_custom_target(rex-kolibri-archive DEPENDS "${REX_KOLIBRI_ARCHIVE}")\n' +
            "# Rex's C++ is beside upstream's in the published cpp zip, and in its own directory in the Rex checkout.\n" +
            "if (NOT DEFINED REX_CPP_DIR)\n" +
            '  if (EXISTS "${EXPO_API_CPP_DIR}/rex")\n' +
            '    set(REX_CPP_DIR "${EXPO_API_CPP_DIR}")\n' +
            "  else ()\n" +
            '    set(REX_CPP_DIR "${CMAKE_CURRENT_LIST_DIR}/../../../../../../packages/dev/improve/rex/android/api/cpp")\n' +
            "  endif ()\n" +
            "endif ()\n" +
            'file(GLOB REX_CORE_SOURCES CONFIGURE_DEPENDS "${REX_CPP_DIR}/rex/*.cpp")\n' +
            'add_library(rex-core SHARED ${REX_CORE_SOURCES} "${REX_CPP_DIR}/kolibri-patches/kolibri/env.cpp")\n' +
            "add_dependencies(rex-core rex-kolibri-archive)\n" +
            "# Exported like the rest of kolibri (the archive is built with default visibility): the JSI bridge calls it here.\n" +
            'set_source_files_properties("${REX_CPP_DIR}/kolibri-patches/kolibri/env.cpp" PROPERTIES COMPILE_OPTIONS "-fvisibility=default")\n' +
            "target_include_directories(rex-core PRIVATE ${REX_CPP_DIR})\n" +
            "target_compile_options(rex-core PRIVATE ${EXPO_MODULES_V2_WARNINGS})\n" +
            "target_link_libraries(rex-core PRIVATE log)\n" +
            "target_include_directories(rex-core PRIVATE $<TARGET_PROPERTY:kolibri-android::kolibri,INTERFACE_INCLUDE_DIRECTORIES>)\n" +
            "target_compile_definitions(rex-core PRIVATE $<TARGET_PROPERTY:kolibri-android::kolibri,INTERFACE_COMPILE_DEFINITIONS>)\n" +
            "target_link_options(rex-core PRIVATE\n" +
            '        "LINKER:--whole-archive" "${REX_KOLIBRI_ARCHIVE}" "LINKER:--no-whole-archive"\n' +
            "        -Wl,--pack-dyn-relocs=android\n" +
            "        # Release compiles with -flto above; the link must run the LTO linker too. Without it,\n" +
            "        # x86_64 RelWithDebInfo leaves thread_local in RexCore.cpp as undefined __tls_get_addr.\n" +
            "        $<$<NOT:$<CONFIG:Debug>>:-flto>\n" +
            ")\n" +
            "\n",
        },
        {
          from: "target_include_directories(expo-modules-v2 PRIVATE\n",
          to:
            "target_include_directories(expo-modules-v2 PRIVATE\n" +
            "        $<TARGET_PROPERTY:kolibri-android::kolibri,INTERFACE_INCLUDE_DIRECTORIES>\n",
        },
        {
          from: "        ${EXPO_API_CPP_DIR}\n",
          to: "        ${EXPO_API_CPP_DIR}\n" + '        "${REX_JSI_INCLUDE_DIR}"\n',
        },
        {
          from: "        kolibri-android::kolibri\n",
          to: "        rex-core\n",
        },
      ],
    },
  ],
  "react/src/main/cpp/expo-modules-v2-react/ReactRuntime.cpp": [
    {
      replacements: [
        {
          from: "#include <kolibri/string_utils.h>\n",
          to:
            "#include <kolibri/string_utils.h>\n" +
            "#include <ReactCommon/CallInvokerHolder.h>\n" +
            "#include <expo-modules-v2/jsi/ModulesHostObject.h>\n",
        },
      ],
    },
    {
      kind: "namespace_definition",
      startsWith: "namespace expo::modules::v2::react {",
      replacements: [
        {
          from:
            "  ReactRuntime::ReactRuntime(\n" +
            "    JNIEnv* env,\n" +
            "    jlong runtimePointer,\n" +
            "    jobject registry,\n" +
            "    jobject asyncContext,\n" +
            "    jstring globalName\n",
          to:
            "  ReactRuntime::ReactRuntime(\n" +
            "    JNIEnv* env,\n" +
            "    jlong runtimePointer,\n" +
            "    jobject registry,\n" +
            "    jobject asyncContext,\n" +
            "    jstring globalName,\n" +
            "    jobject invoker\n",
        },
        {
          from: "      ) {}\n",
          to:
            "      ) {\n" +
            "    using namespace facebook;\n" +
            "    using Holder = facebook::react::CallInvokerHolder;\n" +
            "    auto holder = jni::alias_ref<Holder::javaobject>(static_cast<Holder::javaobject>(invoker));\n" +
            "    std::weak_ptr<facebook::react::CallInvoker> weak = holder->cthis()->getCallInvoker();\n" +
            "    modules()->rustModules().attach(runtime(), {\n" +
            "      .post = [weak](std::function<void()> task) {\n" +
            "        if (auto js = weak.lock()) js->invokeAsync(std::move(task));\n" +
            "      },\n" +
            "      .report = [](facebook::jsi::Runtime& rt, const facebook::jsi::JSError& error) {\n" +
            "        try {\n" +
            '          auto utils = rt.global().getPropertyAsObject(rt, "ErrorUtils");\n' +
            '          utils.getPropertyAsFunction(rt, "reportError").callWithThis(rt, utils, error.value());\n' +
            "        } catch (const facebook::jsi::JSError&) {\n" +
            "          // An exception in the app's error handler must not strand the rest of the batch.\n" +
            "        }\n" +
            "      }\n" +
            "    });\n" +
            "  }\n",
        },
        {
          from: "    jstring globalName\n",
          to: "    jstring globalName,\n" + "    jobject invoker\n",
        },
        {
          from: "        new ReactRuntime(env, runtimePointer, registry, asyncContext, globalName)\n",
          to: "        new ReactRuntime(env, runtimePointer, registry, asyncContext, globalName, invoker)\n",
        },
        {
          from: '        "Ljava/lang/String;)J"\n',
          to: '        "Ljava/lang/String;Lcom/facebook/react/turbomodule/core/interfaces/CallInvokerHolder;)J"\n',
        },
      ],
    },
  ],
  "react/src/main/cpp/expo-modules-v2-react/ReactRuntime.h": [
    {
      kind: "class_specifier",
      startsWith: "class ReactRuntime : public ::expo::modules::v2::jsi::JavaScriptRuntime {",
      replacements: [
        {
          from:
            "    ReactRuntime(\n" +
            "      JNIEnv* env,\n" +
            "      jlong runtimePointer,\n" +
            "      jobject registry,\n" +
            "      jobject asyncContext,\n" +
            "      jstring globalName\n",
          to:
            "    ReactRuntime(\n" +
            "      JNIEnv* env,\n" +
            "      jlong runtimePointer,\n" +
            "      jobject registry,\n" +
            "      jobject asyncContext,\n" +
            "      jstring globalName,\n" +
            "      jobject invoker\n",
        },
        {
          from: "      jstring globalName\n",
          to: "      jstring globalName,\n" + "      jobject invoker\n",
        },
      ],
    },
  ],
  "react/src/main/kotlin/io/github/expo/modules/v2/react/ExpoModulesV2React.kt": [
    {
      kind: "object_declaration",
      startsWith: "object ExpoModulesV2React {",
      replacements: [
        {
          from: "  fun ensureLoaded() = ExpoModulesV2.load()\n",
          to:
            "  fun ensureLoaded() {\n" +
            "    ExpoModulesV2.load()\n" +
            "    // Rex: when Rex started first (Application.onCreate), kolibri already lives in librex-core and\n" +
            "    // the call above was a no-op, so the JSI bridge would never load. A React host needs it: load it\n" +
            "    // here, the first time one attaches. A no-op when the line above loaded it.\n" +
            '    System.loadLibrary("expo-modules-v2")\n' +
            "  }\n",
        },
      ],
    },
  ],
  "react/src/main/kotlin/io/github/expo/modules/v2/react/ReactContextExtensions.kt": [
    {
      replacements: [
        {
          from: "import io.github.expo.modules.v2.ExpoObject\n",
          to:
            "import io.github.expo.modules.v2.ExpoObject\n" +
            "import io.github.expo.modules.v2.JavaScriptThrowable\n",
        },
        {
          from:
            "    return (context as? ReactExpoContext)?.reactContext ?: error(\n" +
            '      "${javaClass.name} belongs to a ${context.javaClass.name}, which has no " +\n' +
            '        "ReactApplicationContext",\n' +
            "    )\n",
          to: "    return (context as? ReactExpoContext)?.reactContext ?: throw NoReactContextException(javaClass.name, context.javaClass.name)\n",
        },
        {
          from: "  }\n" + "\n",
          to:
            "  }\n" +
            "\n" +
            "/**\n" +
            " * A member needs React Native's context, and its module or object belongs to another: a Rex host's modules always do\n" +
            " * (`RexAndroidContext`, in any process, with or without JavaScript), and a process that starts no React host - a\n" +
            " * service's own process - has no React context at all. Rust and JavaScript see the code `ERR_NO_REACT_CONTEXT`.\n" +
            " */\n" +
            "class NoReactContextException(owner: String, context: String) : JavaScriptThrowable(\n" +
            "  \"$owner needs React Native's context, and belongs to a $context, which is not one (a Rex host's modules never \" +\n" +
            '    "are, and a process that starts no React host has none). Use androidContext for the app\'s Context, " +\n' +
            '    "reactContextOrNull to work without one, or a plain @ExpoModule for what only a React host may do",\n' +
            ") {\n" +
            '  override val code: String get() = "ERR_NO_REACT_CONTEXT"\n' +
            "}\n" +
            "\n",
        },
        {
          from:
            " * The Android [Context] of the app this module or shared object belongs to: its\n" +
            " * [reactContext], typed as a plain [Context].\n",
          to:
            " * The Android [Context] of the app this module or shared object belongs to, from its\n" +
            " * [AndroidExpoContext]: the React context, or the Application when a host such as Rex owns the\n" +
            " * module with or without React Native.\n",
        },
        {
          from: "  get() = reactContext\n",
          to:
            "  get() {\n" +
            "    val context = context\n" +
            "    return (context as? AndroidExpoContext)?.androidContext ?: error(\n" +
            '      "${javaClass.name} belongs to a ${context.javaClass.name}, which has no Android Context",\n' +
            "    )\n" +
            "  }\n",
        },
        {
          from: "  get() = reactContextOrNull\n",
          to: "  get() = (contextOrNull as? AndroidExpoContext)?.androidContext\n",
        },
        {
          from: "/** The activity React Native currently runs in, or null when there is none. */\n",
          to: "/** The activity in front, or null when there is none. */\n",
        },
        {
          from: "  get() = reactContextOrNull?.currentActivity\n",
          to: "  get() = (contextOrNull as? AndroidExpoContext)?.currentActivity\n",
        },
      ],
    },
  ],
  "react/src/main/kotlin/io/github/expo/modules/v2/react/ReactExpoContext.kt": [
    {
      replacements: [
        {
          from: "open class ReactExpoContext(val reactContext: ReactApplicationContext) : ExpoContext()\n",
          to:
            "open class ReactExpoContext(val reactContext: ReactApplicationContext) : ExpoContext(), AndroidExpoContext {\n" +
            "  override val androidContext: android.content.Context\n" +
            "    get() = reactContext\n" +
            "\n" +
            "  override val currentActivity: android.app.Activity?\n" +
            "    get() = reactContext.currentActivity\n" +
            "}\n",
        },
      ],
    },
  ],
  "react/src/main/kotlin/io/github/expo/modules/v2/react/ReactRuntime.kt": [
    {
      replacements: [
        {
          from: "import com.facebook.react.bridge.ReactApplicationContext\n",
          to:
            "import com.facebook.react.bridge.ReactApplicationContext\n" +
            "import com.facebook.react.turbomodule.core.interfaces.CallInvokerHolder\n",
        },
        {
          from: "import io.github.expo.kolibri.CalledFromNative\n",
          to:
            "import io.github.expo.kolibri.CalledFromNative\n" +
            "import io.github.expo.modules.v2.ExpoContext\n",
        },
      ],
    },
    {
      kind: "class_declaration",
      startsWith: '@CalledFromNative(by = "expo-modules-v2-react/ReactRuntime.h")',
      replacements: [
        {
          from: "  context: ReactExpoContext,\n",
          to:
            "  // Any context: a ReactExpoContext of this app, or one a host shares across React hosts (Rex).\n" +
            "  context: ExpoContext,\n" +
            "  /** The React Native app this runtime belongs to. */\n" +
            "  val reactContext: ReactApplicationContext,\n",
        },
        {
          from: "  NativePointer(nativeCreate(jsRuntimePointer, context.moduleRegistry, asyncContext, globalName)),\n",
          to:
            "  NativePointer(nativeCreate(jsRuntimePointer, context.moduleRegistry, asyncContext, globalName,\n" +
            "    requireNotNull(reactContext.getJSCallInvokerHolder()))),\n",
        },
        {
          from:
            ") {\n" + "  val reactContext: ReactApplicationContext = context.reactContext\n" + "\n",
          to: ") {\n",
        },
        {
          from:
            "      reactContext: ReactApplicationContext,\n" +
            "      globalName: String = DEFAULT_GLOBAL_NAME,\n" +
            "      context: ReactExpoContext? = null,\n",
          to:
            "      reactContext: ReactApplicationContext,\n" +
            "      globalName: String = DEFAULT_GLOBAL_NAME,\n" +
            "      context: ExpoContext? = null,\n",
        },
        {
          from: "      context: ReactExpoContext? = null,\n",
          to: "      context: ExpoContext? = null,\n",
        },
        {
          from: "      require(context == null || context.reactContext === reactContext) {\n",
          to: "      require(context !is ReactExpoContext || context.reactContext === reactContext) {\n",
        },
        {
          from: "        context = context ?: ReactExpoContext(reactContext),\n",
          to:
            "        context = context ?: ReactExpoContext(reactContext),\n" +
            "        reactContext = reactContext,\n",
        },
        {
          from: "      globalName: String,\n",
          to: "      globalName: String,\n" + "      invoker: CallInvokerHolder,\n",
        },
      ],
    },
  ],
};
