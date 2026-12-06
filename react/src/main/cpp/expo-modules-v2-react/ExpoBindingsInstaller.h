#pragma once

#include <functional>
#include <string_view>

#include <jni.h>

#include <fbjni/fbjni.h>
#include <jsi/jsi.h>

namespace facebook::react {
  // React Native's `react/runtime/BindingsInstaller.h`, which its prefab does not ship. Declared here
  // with the same layout: React Native calls the virtual below on the installer it is handed.
  class BindingsInstaller {
  public:
    virtual std::function<void(jsi::Runtime& runtime)> getBindingsInstallFunc() {
      return nullptr;
    }
  };
} // namespace facebook::react

namespace expo::modules::v2::react {
  /**
   * The C++ half of `io.github.expo.modules.v2.react.ExpoBindingsInstaller`, the `BindingsInstaller`
   * an app hands React Native's `ReactHostDelegate`. React Native runs its install function on the JS
   * thread once the runtime exists and before the bundle is evaluated; it calls the Kotlin
   * `install` callback with the runtime's address, which attaches the Expo Modules v2 runtime.
   *
   * React Native reaches this object through the Java installer's `HybridData`, as a
   * `JBindingsInstaller*` (`react/runtime/jni/JBindingsInstaller.h`, also unshipped): fbjni's
   * `BaseHybridClass` first, `BindingsInstaller` second. This class has that layout without fbjni's
   * `HybridClass` templates, which nothing here needs: the natives are registered through kolibri
   * like the rest of this library, the `HybridData` is made in Kotlin, and only storing this object
   * in it goes through fbjni.
   */
  class ExpoBindingsInstaller final
    : public facebook::jni::detail::BaseHybridClass, public facebook::react::BindingsInstaller {
  public:
    static constexpr std::string_view descriptor = "io/github/expo/modules/v2/react/ExpoBindingsInstaller";

    // Registers `initHybrid`. Call once from this library's JNI_OnLoad.
    static void registerNatives(JNIEnv* env);

    /**
     * Made by the `initHybrid` native: calls [onInstall], a static method of [clazz] (the Kotlin
     * class), with [install], a `(Long) -> Unit`.
     */
    ExpoBindingsInstaller(JNIEnv* env, jclass clazz, jmethodID onInstall, jobject install);

    ~ExpoBindingsInstaller() override;

    std::function<void(facebook::jsi::Runtime& runtime)> getBindingsInstallFunc() override;

    /** Calls the Kotlin `install` callback with [runtime]'s address. On the JS thread. */
    void install(facebook::jsi::Runtime& runtime) const;

  private:
    // Global references, deleted with this object, which the `HybridData` owns: the Kotlin class and
    // its static `onInstall(install, runtimePointer)`, and the `install` callback to pass it.
    jclass class_;
    jmethodID onInstall_;
    jobject install_;
  };
} // namespace expo::modules::v2::react
