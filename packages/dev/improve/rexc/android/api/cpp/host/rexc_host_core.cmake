# Builds librexc-core from Rexc's C ABI sources and a standalone kolibri tree (no React Native, no JSI).
# Included from host/CMakeLists.txt or from android/cpp/CMakeLists.txt with -DREXC_HOST_CORE_ONLY=ON.

if (NOT DEFINED REXC_CPP_DIR)
  message(FATAL_ERROR "Pass -DREXC_CPP_DIR to Rexc's android/cpp tree (rexc/ and kolibri-patches/).")
endif ()

if (NOT DEFINED KOLIBRI_DIR)
  message(FATAL_ERROR "Pass -DKOLIBRI_DIR to unpacked kolibri C++ sources (see REXC.md).")
endif ()

if (NOT DEFINED JAVA_HOME)
  if (DEFINED ENV{JAVA_HOME})
    set(JAVA_HOME "$ENV{JAVA_HOME}")
  elseif (APPLE)
    execute_process(
      COMMAND /usr/libexec/java_home
      OUTPUT_VARIABLE JAVA_HOME
      OUTPUT_STRIP_TRAILING_WHITESPACE
      RESULT_VARIABLE JAVA_HOME_RESULT
    )
    if (NOT JAVA_HOME_RESULT EQUAL 0)
      message(FATAL_ERROR "JAVA_HOME is not set and /usr/libexec/java_home failed; pass -DJAVA_HOME=<jdk>.")
    endif ()
  endif ()
endif ()

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

add_subdirectory(${KOLIBRI_DIR} kolibri-build)

file(GLOB_RECURSE REXC_CORE_SOURCES CONFIGURE_DEPENDS "${REXC_CPP_DIR}/rexc/*.cpp")
add_library(rexc-core SHARED ${REXC_CORE_SOURCES})
add_dependencies(rexc-core kolibri)
target_include_directories(rexc-core PUBLIC
  $<TARGET_PROPERTY:kolibri,INTERFACE_INCLUDE_DIRECTORIES>)
target_compile_definitions(rexc-core PUBLIC
  $<TARGET_PROPERTY:kolibri,INTERFACE_COMPILE_DEFINITIONS>)
if (APPLE)
  target_link_options(rexc-core PRIVATE "LINKER:-force_load,$<TARGET_FILE:kolibri>")
else ()
  target_link_options(rexc-core PRIVATE "LINKER:--whole-archive" "$<TARGET_FILE:kolibri>" "LINKER:--no-whole-archive")
endif ()
find_package(Threads REQUIRED)
target_link_libraries(rexc-core PRIVATE Threads::Threads)
target_compile_options(rexc-core PRIVATE -Wall -Wextra -Werror)