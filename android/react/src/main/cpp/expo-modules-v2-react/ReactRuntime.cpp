#include "ReactRuntime.h"

#include <kolibri/string_utils.h>
#include <ReactCommon/CallInvokerHolder.h>
#include <expo-modules-v2/jsi/ModulesHostObject.h>

namespace expo::modules::v2::react {
  ReactRuntime::ReactRuntime(
    JNIEnv* env,
    jlong runtimePointer,
    jobject registry,
    jobject asyncContext,
    jstring globalName,
    jobject invoker
  ) : ::expo::modules::v2::jsi::JavaScriptRuntime(
        env,
        registry,
        asyncContext,
        *reinterpret_cast<facebook::jsi::Runtime*>(runtimePointer),
        "react-native",
        kolibri::toStdString(env, globalName)
      ) {
    using namespace facebook;
    using Holder = facebook::react::CallInvokerHolder;
    auto holder = jni::alias_ref<Holder::javaobject>(static_cast<Holder::javaobject>(invoker));
    std::weak_ptr<facebook::react::CallInvoker> weak = holder->cthis()->getCallInvoker();
    modules()->rustModules().attach(runtime(), {
      .post = [weak](std::function<void()> task) {
        if (auto js = weak.lock()) js->invokeAsync(std::move(task));
      },
      .report = [](facebook::jsi::Runtime& rt, const facebook::jsi::JSError& error) {
        try {
          auto utils = rt.global().getPropertyAsObject(rt, "ErrorUtils");
          utils.getPropertyAsFunction(rt, "reportError").callWithThis(rt, utils, error.value());
        } catch (const facebook::jsi::JSError&) {
          // An exception in the app's error handler must not strand the rest of the batch.
        }
      }
    });
  }

  // Mirrors HermesRuntime::nativeCreate: a static native that mints the pointer, cast through the
  // base so it round-trips unchanged when the base's instance methods recover their receiver.
  jlong ReactRuntime::nativeCreate(
    JNIEnv* env,
    jlong runtimePointer,
    jobject registry,
    jobject asyncContext,
    jstring globalName,
    jobject invoker
  ) {
    return reinterpret_cast<jlong>(
      static_cast<::expo::modules::v2::jsi::JavaScriptRuntime*>(
        new ReactRuntime(env, runtimePointer, registry, asyncContext, globalName, invoker)
      )
    );
  }

  void ReactRuntime::registerNatives(JNIEnv* env) {
    // Explicit signature: Kotlin declares the parameters as ModuleRegistry/AsyncContext, while the
    // C++ target takes plain jobjects (which would derive as Ljava/lang/Object;).
    kolibri::registerNative<ReactRuntime>(env)
      .method<&ReactRuntime::nativeCreate>(
        "nativeCreate",
        "(JLio/github/expo/modules/v2/modules/ModuleRegistry;Lio/github/expo/modules/v2/async/AsyncContext;"
        "Ljava/lang/String;Lcom/facebook/react/turbomodule/core/interfaces/CallInvokerHolder;)J"
      )
      .commit();
  }
} // namespace expo::modules::v2::react
