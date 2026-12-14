cmake_minimum_required(VERSION 3.22)
project(expo-modules-v2-android CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

if (NOT DEFINED EXPO_API_CPP_DIR)
  if (EXISTS "${CMAKE_CURRENT_LIST_DIR}/expo-modules-v2")
    set(EXPO_API_CPP_DIR "${CMAKE_CURRENT_LIST_DIR}")
  else ()
    set(EXPO_API_CPP_DIR "${CMAKE_CURRENT_LIST_DIR}/../../../../api/src/main/cpp")
  endif ()
endif ()

option(EXPO_MODULES_V2_WERROR "Treat warnings in Expo Modules v2 sources as errors" OFF)
if (EXPO_MODULES_V2_WERROR)
  set(EXPO_MODULES_V2_WARNINGS -Wall -Wextra -Wpedantic -Werror)
else ()
  set(EXPO_MODULES_V2_WARNINGS -Wall -Wextra -Wpedantic)
endif ()

set(CMAKE_CXX_VISIBILITY_PRESET hidden)
set(CMAKE_VISIBILITY_INLINES_HIDDEN ON)

add_compile_options($<$<NOT:$<CONFIG:Debug>>:-flto>)

# JVM unit tests on the host build librex-core through android/cpp/host/CMakeLists.txt (or
# -DREX_HOST_CORE_ONLY=ON here); this React Native prefab path is for apps with RN only.
option(REX_HOST_CORE_ONLY "Build only librex-core from kolibri sources (see REX.md)" OFF)
if (REX_HOST_CORE_ONLY)
  if (NOT DEFINED REX_CPP_DIR)
    if (EXISTS "${CMAKE_CURRENT_LIST_DIR}/rex/rex_android.h")
      set(REX_CPP_DIR "${CMAKE_CURRENT_LIST_DIR}")
    else ()
      set(REX_CPP_DIR "${CMAKE_CURRENT_LIST_DIR}/../../../../api/src/main/cpp")
    endif ()
  endif ()
  if (EXISTS "${CMAKE_CURRENT_LIST_DIR}/host/rex_host_core.cmake")
    set(_REX_HOST_CORE_CMAKE "${CMAKE_CURRENT_LIST_DIR}/host/rex_host_core.cmake")
  else ()
    set(_REX_HOST_CORE_CMAKE "${REX_CPP_DIR}/host/rex_host_core.cmake")
  endif ()
  include("${_REX_HOST_CORE_CMAKE}")
  return()
endif ()

find_package(ReactAndroid REQUIRED CONFIG)
add_library(jsi ALIAS ReactAndroid::jsi)

find_package(kolibri-android REQUIRED CONFIG)

find_package(fbjni REQUIRED CONFIG)
set(EXPO_MODULES_V2_REACT_NATIVE_FLAGS
        -DRN_SERIALIZABLE_STATE=1
        -DFOLLY_NO_CONFIG=1
        -DFOLLY_HAVE_CLOCK_GETTIME=1
        -DFOLLY_USE_LIBCPP=1
        -DFOLLY_CFG_NO_COROUTINES=1
        -DFOLLY_MOBILE=1
        -DFOLLY_HAVE_RECVMMSG=1
        -DFOLLY_HAVE_PTHREAD=1
        -DFOLLY_HAVE_XSI_STRERROR_R=1
)

if (NOT DEFINED REX_JSI_DIR)
  if (EXISTS "${EXPO_API_CPP_DIR}/rex-jsi")
    set(REX_JSI_DIR "${EXPO_API_CPP_DIR}/rex-jsi")
  else ()
    set(REX_JSI_DIR "${CMAKE_CURRENT_LIST_DIR}/../../../../../rex-apple/Sources/rex-jsi")
  endif ()
endif ()
get_filename_component(REX_JSI_INCLUDE_DIR "${REX_JSI_DIR}" DIRECTORY)

add_subdirectory(${EXPO_API_CPP_DIR}/expo-jsi expo-jsi-build)

file(GLOB_RECURSE EXPO_MODULES_V2_SOURCES CONFIGURE_DEPENDS
        "${EXPO_API_CPP_DIR}/expo-modules-v2/*.cpp"
        "${REX_JSI_DIR}/*.cpp"
)
list(REMOVE_ITEM EXPO_MODULES_V2_SOURCES "${EXPO_API_CPP_DIR}/expo-modules-v2/OnLoad.cpp")

file(GLOB_RECURSE EXPO_MODULES_V2_REACT_SOURCES CONFIGURE_DEPENDS
        "${CMAKE_CURRENT_SOURCE_DIR}/expo-modules-v2-react/*.cpp"
)

# --- Rex: librex-core, the JSI-free core (kolibri, the one copy in the process, plus the Rex C ABI) ---
# kolibri-android is a static archive: every .so that linked it would carry its own copy, with its own
# per-thread binary buffer and cached JavaVM. librex-core takes all of it (whole-archive, symbols kept
# exported) and libexpo-modules-v2 links librex-core instead, so the two share one copy.
#
# All of it but env.cpp.o, which Rex replaces (kolibri-patches/kolibri/env.cpp; UPSTREAM.md): kolibri kept each
# thread's JNIEnv forever, and a thread JNA or jni-rs detached and Rex then called on crashed. The archive is copied
# without that member and the replacement compiled in.
set(REX_KOLIBRI_ARCHIVE "${CMAKE_CURRENT_BINARY_DIR}/libkolibri-rex.a")
add_custom_command(
        OUTPUT "${REX_KOLIBRI_ARCHIVE}"
        COMMAND ${CMAKE_COMMAND} -E copy "$<TARGET_FILE:kolibri-android::kolibri>" "${REX_KOLIBRI_ARCHIVE}"
        COMMAND "${CMAKE_AR}" d "${REX_KOLIBRI_ARCHIVE}" env.cpp.o
        DEPENDS "$<TARGET_FILE:kolibri-android::kolibri>"
        VERBATIM
)
add_custom_target(rex-kolibri-archive DEPENDS "${REX_KOLIBRI_ARCHIVE}")
file(GLOB REX_CORE_SOURCES CONFIGURE_DEPENDS "${EXPO_API_CPP_DIR}/rex/*.cpp")
add_library(rex-core SHARED ${REX_CORE_SOURCES} "${EXPO_API_CPP_DIR}/kolibri-patches/kolibri/env.cpp")
add_dependencies(rex-core rex-kolibri-archive)
# Exported like the rest of kolibri (the archive is built with default visibility): the JSI bridge calls it here.
set_source_files_properties("${EXPO_API_CPP_DIR}/kolibri-patches/kolibri/env.cpp" PROPERTIES COMPILE_OPTIONS "-fvisibility=default")
target_include_directories(rex-core PRIVATE ${EXPO_API_CPP_DIR})
target_compile_options(rex-core PRIVATE ${EXPO_MODULES_V2_WARNINGS})
target_link_libraries(rex-core PRIVATE log)
target_include_directories(rex-core PRIVATE $<TARGET_PROPERTY:kolibri-android::kolibri,INTERFACE_INCLUDE_DIRECTORIES>)
target_compile_definitions(rex-core PRIVATE $<TARGET_PROPERTY:kolibri-android::kolibri,INTERFACE_COMPILE_DEFINITIONS>)
target_link_options(rex-core PRIVATE
        "LINKER:--whole-archive" "${REX_KOLIBRI_ARCHIVE}" "LINKER:--no-whole-archive"
        -Wl,--pack-dyn-relocs=android
        # Release compiles with -flto above; the link must run the LTO linker too. Without it,
        # x86_64 RelWithDebInfo leaves thread_local in RexCore.cpp as undefined __tls_get_addr.
        $<$<NOT:$<CONFIG:Debug>>:-flto>
)

add_library(expo-modules-v2 SHARED
        ${EXPO_MODULES_V2_SOURCES}
        ${EXPO_MODULES_V2_REACT_SOURCES}
)

target_include_directories(expo-modules-v2 PRIVATE
        $<TARGET_PROPERTY:kolibri-android::kolibri,INTERFACE_INCLUDE_DIRECTORIES>
        ${EXPO_API_CPP_DIR}
        "${REX_JSI_INCLUDE_DIR}"
        ${CMAKE_CURRENT_SOURCE_DIR}
)

target_compile_options(expo-modules-v2 PRIVATE ${EXPO_MODULES_V2_WARNINGS} ${EXPO_MODULES_V2_REACT_NATIVE_FLAGS})

# Hidden visibility cannot reach template parameter objects of a default-visibility type, such as
# the std::array JNI signatures kolibri passes as template arguments, and their mangled names spell
# the string out one character at a time. Nothing outside this library refers to them. Every other
# exported symbol, typeinfo and vtables included, stays exported.
set(EXPO_MODULES_V2_VERSION_SCRIPT "${CMAKE_CURRENT_BINARY_DIR}/expo-modules-v2.map")
file(WRITE "${EXPO_MODULES_V2_VERSION_SCRIPT}" "{\n  global: *;\n  local: _ZTA*;\n};\n")

target_link_options(expo-modules-v2 PRIVATE
        # kolibri's prebuilt archive is compiled with default visibility; keep its symbols local too.
        -Wl,--exclude-libs,ALL
        "-Wl,--version-script=${EXPO_MODULES_V2_VERSION_SCRIPT}"
        # Android's packed relocation format, which the loader reads from API 23 (this AAR needs 24).
        -Wl,--pack-dyn-relocs=android
        $<$<NOT:$<CONFIG:Debug>>:-flto>
        # Folds identical functions, mostly template instances that differ only in type. Safe here:
        # neither the bridge nor kolibri compares function addresses.
        $<$<NOT:$<CONFIG:Debug>>:-Wl,--icf=all>
)

# `log` is for __android_log_print, the only place ExpoModulesCore.nativeLog can write on Android.
# jsi is not listed: expo-jsi links it PUBLIC.
target_link_libraries(expo-modules-v2 PRIVATE
        rex-core
        expo-jsi
        ReactAndroid::reactnative
        fbjni::fbjni
        log
)
