// kolibri's headers first: fbjni's `makeNativeMethod` macro breaks kolibri's native_method.h when it
// comes first.
#include <kolibri/env.h>
#include <kolibri/exception.h>
#include <kolibri/native_method.h>

#include "ExpoBindingsInstaller.h"

#include <cstdint>
#include <memory>

namespace expo::modules::v2::react {
  namespace {
    // The install function. A named type rather than a lambda: std::function keeps its type's name,
    // three times over, and a lambda's names the whole enclosing function.
    struct Install {
      const ExpoBindingsInstaller* installer;

      void operator()(facebook::jsi::Runtime& runtime) const {
        installer->install(runtime);
      }
    };

    // The `initHybrid` static native: makes [hybridData], which the Kotlin constructor passes to
    // `BindingsInstaller`, own a new installer that calls [install].
    //
    // noexcept, so kolibri binds it without a C++-to-Java exception guard: a failed JNI call returns
    // with its Java exception pending, which the Kotlin constructor then throws.
    void initHybrid(
      JNIEnv* env,
      kolibri::JavaReceiver clazz,
      jobject hybridData,
      jobject install
    ) noexcept {
      const jmethodID onInstall =
        env->GetStaticMethodID(clazz.asClass(), "onInstall", "(Lkotlin/jvm/functions/Function1;J)V");
      // What fbjni's own (inline) getHolder() reads: the HybridData's Destructor, which owns the pointer.
      const jclass dataClass = env->GetObjectClass(hybridData);
      const jfieldID destructorField = onInstall == nullptr
        ? nullptr
        : env->GetFieldID(dataClass, "mDestructor", "Lcom/facebook/jni/HybridData$Destructor;");
      env->DeleteLocalRef(dataClass);
      if (destructorField == nullptr) {
        return;
      }
      const jobject destructor = env->GetObjectField(hybridData, destructorField);

      // fbjni is initialized by then: HybridData's static initializer loads it, and so does React
      // Native's BindingsInstaller, the Kotlin class's superclass.
      using Destructor = facebook::jni::detail::HybridDestructor;
      facebook::jni::wrap_alias(static_cast<Destructor::javaobject>(destructor))
        ->setNativePointer(std::unique_ptr<facebook::jni::detail::BaseHybridClass>(
          new ExpoBindingsInstaller(env, clazz.asClass(), onInstall, install)));
      env->DeleteLocalRef(destructor);
    }
  } // namespace

  ExpoBindingsInstaller::ExpoBindingsInstaller(JNIEnv* env, jclass clazz, jmethodID onInstall, jobject install)
    : class_(static_cast<jclass>(env->NewGlobalRef(clazz))), onInstall_(onInstall), install_(env->NewGlobalRef(install)) {}

  ExpoBindingsInstaller::~ExpoBindingsInstaller() {
    JNIEnv* env = kolibri::getEnv();
    env->DeleteGlobalRef(install_);
    env->DeleteGlobalRef(class_);
  }

  std::function<void(facebook::jsi::Runtime& runtime)> ExpoBindingsInstaller::getBindingsInstallFunc() {
    // React Native calls it right away, while it still holds the Java installer and so this object.
    // A pointer alone keeps the function trivially copyable and inside std::function's buffer.
    return Install{this};
  }

  void ExpoBindingsInstaller::install(facebook::jsi::Runtime& runtime) const {
    JNIEnv* env = kolibri::getEnv();
    const jvalue args[] = {
      {.l = install_},
      {.j = static_cast<jlong>(reinterpret_cast<std::intptr_t>(&runtime))},
    };
    env->CallStaticVoidMethodA(class_, onInstall_, args);
    kolibri::checkAndThrowPending(env);
  }

  void ExpoBindingsInstaller::registerNatives(JNIEnv* env) {
    kolibri::registerNative<ExpoBindingsInstaller>(env)
      .method<&initHybrid>(
        "initHybrid", "(Lcom/facebook/jni/HybridData;Lkotlin/jvm/functions/Function1;)V")
      .commit();
  }
} // namespace expo::modules::v2::react
