cmake_minimum_required(VERSION 3.18)
project(rexc-host-core CXX)

# Standalone entry for JVM unit tests on the host (macOS or Linux): configure this directory, not
# android/cpp/CMakeLists.txt, which needs React Native's prefab.

if (NOT DEFINED REXC_CPP_DIR)
  set(REXC_CPP_DIR "${CMAKE_CURRENT_LIST_DIR}/..")
endif ()

include("${CMAKE_CURRENT_LIST_DIR}/rexc_host_core.cmake")