#include <expo-modules-v2/jni/JDynamicTypes.h>

#include <stdexcept>

#include <expo-modules-v2/utils/Throw.h>

namespace expo::modules::v2 {
  CppType JDynamicTypes::kindOf(JNIEnv* env, jobject obj) {
    const jint raw = kindOf_(env, obj);
    if (raw < 0) {
      throwRuntimeError({
        "Cannot convert Java object to a JS value: unsupported class. If it is a record, no "
        "registered index has its codec - register discoveredExpoTypes() at startup with "
        "ExpoTypes.register(index), or register a hand-written codec with RecordRegistry.register.",
      });
    }
    return static_cast<CppType>(raw);
  }
}
