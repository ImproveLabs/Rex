#pragma once

#include <string_view>

#include <jni.h>

#include <kolibri/JavaClass.h>
#include <kolibri/Ref.h>
#include <kolibri/array.h>
#include <kolibri/members/StaticMethod.h>

namespace expo::modules::v2 {
  struct JViewPropsInput : kolibri::JavaClass<JViewPropsInput> {
    static constexpr std::string_view descriptor = "io/github/expo/modules/v2/views/ViewPropsInput";

    /**
     * The calling thread's object array, which `decode` clears after reading it: a commit's props that
     * cross as JNI objects go there, in index order.
     */
    static kolibri::Ref<kolibri::JObjectArray> prepareObjects(JNIEnv* env);

  private:
    static constexpr StaticMethod<
      "prepareObjects",
      kolibri::Ref<kolibri::JObjectArray>()
    > prepareObjects_{};
  };
} // namespace expo::modules::v2
