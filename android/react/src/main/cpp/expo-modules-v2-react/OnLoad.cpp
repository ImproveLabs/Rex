#include <jni.h>

#include "ReactRuntime.h"
#include "views/ExpoViewRegistry.h"

#include <expo-modules-v2/jni/JAsyncContext.h>
#include <expo-modules-v2/jni/JEventSupport.h>
#include <expo-modules-v2/jni/JModuleRegistry.h>
#include <expo-modules-v2/jni/JSharedObjectRegistry.h>
#include <expo-modules-v2/jsi/AttachedRuntime.h>
#include <expo-modules-v2/jsi/JavaScriptFunction.h>
#include <expo-modules-v2/jsi/JavaScriptObject.h>
#include <expo-modules-v2/jsi/JavaScriptRuntime.h>
#include <expo-modules-v2/jsi/JavaScriptValue.h>
#include <expo-modules-v2/views/ViewPropsNatives.h>
#include <kolibri/NativeObject.h>
#include <kolibri/binary/BinaryBuffer.h>
#include <kolibri/env.h>

// Last: it brings in fbjni, whose `makeNativeMethod` macro breaks kolibri's headers included after it.
#include "ExpoBindingsInstaller.h"

// The Android build ships one .so, so this replaces :api's own OnLoad.cpp (excluded from the CMake
// glob) and registers the Android runtime's natives alongside the shared ones.
JNIEXPORT jint JNICALL JNI_OnLoad(JavaVM* vm, void*) {
  expo::kolibri::initVM(vm);
  JNIEnv* env = expo::kolibri::getEnv();
  expo::kolibri::JNativeObject::registerNatives(env);
  expo::kolibri::binary::BinaryBuffer::registerNatives(env);
  expo::modules::v2::jsi::JavaScriptValue::registerNatives(env);
  expo::modules::v2::jsi::JavaScriptObject::registerNatives(env);
  expo::modules::v2::jsi::JavaScriptFunction::registerNatives(env);
  expo::modules::v2::jsi::JavaScriptRuntime::registerNatives(env);
  expo::modules::v2::jsi::AttachedRuntime::registerNatives(env);
  expo::modules::v2::JAsyncContext::registerNatives(env);
  expo::modules::v2::JEventNatives::registerNatives(env);
  expo::modules::v2::JSharedObjectRegistry::registerNatives(env);
  expo::modules::v2::JModuleRegistry::registerNatives(env);
  expo::modules::v2::react::ReactRuntime::registerNatives(env);
  expo::modules::v2::views::ViewPropsNatives::registerNatives(env);
  expo::modules::v2::react::views::ExpoViewRegistry::registerNatives(env);
  expo::modules::v2::react::ExpoBindingsInstaller::registerNatives(env);
  return JNI_VERSION_1_6;
}
