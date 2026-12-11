#pragma once

#include <string_view>
#include <vector>

#include <jni.h>

#include <kolibri/JavaClass.h>

#include <expo-modules-v2/descriptor/ViewPropSpec.h>

namespace expo::modules::v2 {
  struct JViewPropsDecoder : kolibri::JavaClass<JViewPropsDecoder> {
    static constexpr std::string_view descriptor = "io/github/expo/modules/v2/views/ViewPropsDecoder";

    struct Accessors : BaseAccessors {
      std::vector<descriptor::ViewPropSpec> encodeSpec(JNIEnv* env) const;
    };

  private:
    static constexpr Method<"encodeSpec", jint()> encodeSpec{};
  };
} // namespace expo::modules::v2
