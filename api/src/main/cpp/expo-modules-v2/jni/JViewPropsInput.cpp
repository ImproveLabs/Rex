#include <expo-modules-v2/jni/JViewPropsInput.h>

namespace expo::modules::v2 {
  kolibri::Ref<kolibri::JObjectArray> JViewPropsInput::prepareObjects(JNIEnv* env) {
    return prepareObjects_(env);
  }
} // namespace expo::modules::v2
