#pragma once

#include <memory>
#include <optional>
#include <string>
#include <string_view>

#include <jni.h>

#include <kolibri/JavaClass.h>
#include <kolibri/Ref.h>
#include <kolibri/class.h>
#include <kolibri/members/StaticMethod.h>

#include <expo-modules-v2/descriptor/ModuleDescriptorPayload.h>
#include <expo-modules-v2/jni/JRecordSchemaData.h>
#include <expo-modules-v2/jni/JSharedObject.h>
#include <expo-modules-v2/records/RecordSchema.h>

namespace expo::modules::v2 {
  /**
   * `io.github.expo.modules.v2.ExpoTypes`: the shared object classes and record schemas the Kotlin side
   * knows, by the ids it gave them.
   */
  struct JExpoTypes : kolibri::JavaClass<JExpoTypes> {
    static constexpr std::string_view descriptor = "io/github/expo/modules/v2/ExpoTypes";

    struct ClassExports {
      std::string jsName;
      descriptor::ModuleDescriptorPayload descriptor;
      /** Whether the class overrides `SharedObject.getAdditionalMemoryPressure`. */
      bool reportsMemoryPressure = false;
    };

    /** The shared class id of [instance]; the per-instance id is `objects::ObjectId`. */
    static int classIdOf(JNIEnv* env, jobject instance);

    static void release(JNIEnv* env, jobject instance);

    static std::optional<ClassExports> encodeClass(JNIEnv* env, int classId, jclass declaringClass);

    static kolibri::Ref<kolibri::JClass> sharedClassOf(JNIEnv* env, int classId);

    static std::optional<std::string> classDescriptorOf(JNIEnv* env, int classId);

    /** The schema of the record [schemaId], which the Kotlin side gave a record class. */
    static std::unique_ptr<RecordSchema> fetchSchema(JNIEnv* env, jint schemaId);

    /** [record] as a map of its fields, or null when it is not a record. */
    static constexpr StaticMethod<"dynamicRecordToMap", kolibri::Ref<kolibri::JMap>(jobject)> dynamicRecordToMap{};

  private:
    // clang-format off
    static constexpr StaticMethod<"classIdOf", jint(kolibri::Ref<JSharedObject>)> classIdOf_{};
    static constexpr StaticMethod<"release", void(kolibri::Ref<JSharedObject>)> release_{};
    static constexpr StaticMethod<"encodeClass", kolibri::Ref<kolibri::JString>(jint)> encodeClass_{};
    static constexpr StaticMethod<"sharedClassOf", kolibri::Ref<kolibri::JClass>(jint)> sharedClassOf_{};
    static constexpr StaticMethod<"classDescriptorOf", kolibri::Ref<kolibri::JString>(jint)> classDescriptorOf_{};
    static constexpr StaticMethod<"fetchSchema", kolibri::Ref<JRecordSchemaData>(jint)> fetchSchema_{};
    // clang-format on
  };
} // namespace expo::modules::v2
