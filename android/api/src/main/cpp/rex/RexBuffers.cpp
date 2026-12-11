// Rex buffers on Android (rex_buffers.h): the table Rust uses to allocate, adopt and release
// dev.improve.rex.RexBuffer objects. JSI-free, like the rest of librex-core.

#include "rex_buffers.h"

#include <cstdlib>
#include <cstring>
#include <string>

#include <kolibri/env.h>
#include <kolibri/string_utils.h>

namespace rex::android::buffers {
  namespace {
    struct Classes {
      jclass buffer = nullptr;            // dev/improve/rex/RexBuffer (global)
      jmethodID allocate = nullptr;       // static RexBuffer allocate(int)
      jmethodID close = nullptr;          // void close()
      jmethodID recordLayout = nullptr;   // String recordLayout(String)
      jfieldID io = nullptr;              // ByteBuffer io
      jfieldID closed = nullptr;          // volatile boolean closed
      jclass throwableHelper = nullptr;   // io/github/expo/modules/v2/errors/ThrowableHelper (global)
      jmethodID describe = nullptr;
    };

    // Filled in JNI_OnLoad, where FindClass sees the app's class loader (see RexCore.cpp).
    Classes gClasses;

    char* copyString(const std::string& value) {
      char* copy = static_cast<char*>(std::malloc(value.size() + 1));
      std::memcpy(copy, value.data(), value.size());
      copy[value.size()] = '\0';
      return copy;
    }

    void setError(rex_error** out, const std::string& code, const std::string& message) {
      if (out == nullptr) {
        return;
      }
      auto* error = static_cast<rex_error*>(std::malloc(sizeof(rex_error)));
      error->code = copyString(code);
      error->message = copyString(message);
      *out = error;
    }

    /** Turns a pending Kotlin exception into *error (code and message as Expo describes them). */
    bool takeException(JNIEnv* env, rex_error** error) {
      if (!env->ExceptionCheck()) [[likely]] {
        return false;
      }
      jthrowable throwable = env->ExceptionOccurred();
      env->ExceptionClear();
      auto description = static_cast<jobjectArray>(
        env->CallStaticObjectMethod(gClasses.throwableHelper, gClasses.describe, throwable)
      );
      if (env->ExceptionCheck() || description == nullptr) {
        env->ExceptionClear();
        setError(error, "ERR_REX_UNKNOWN", "a Kotlin exception could not be described");
      } else {
        auto code = static_cast<jstring>(env->GetObjectArrayElement(description, 0));
        auto message = static_cast<jstring>(env->GetObjectArrayElement(description, 1));
        setError(error, expo::kolibri::toStdString(env, code), expo::kolibri::toStdString(env, message));
        env->DeleteLocalRef(code);
        env->DeleteLocalRef(message);
        env->DeleteLocalRef(description);
      }
      env->DeleteLocalRef(throwable);
      return true;
    }

    int32_t allocate(int64_t len, rex_buffer_ref* out, rex_error** error) {
      if (len < 0 || len > INT32_MAX) {
        setError(error, "ERR_REX_BUFFER_RANGE", std::to_string(len) + " bytes is outside 0..2147483647");
        return -1;
      }
      JNIEnv* env = expo::kolibri::getEnv();
      jobject local = env->CallStaticObjectMethod(gClasses.buffer, gClasses.allocate, static_cast<jint>(len));
      if (takeException(env, error)) {
        return -1;
      }
      const int32_t status = adoptOn(env, local, out, error);
      env->DeleteLocalRef(local);
      return status;
    }

    int32_t adopt(void* object, rex_buffer_ref* out, rex_error** error) {
      return adoptOn(expo::kolibri::getEnv(), static_cast<jobject>(object), out, error);
    }

    void* retain(void* ref) {
      return expo::kolibri::getEnv()->NewGlobalRef(static_cast<jobject>(ref));
    }

    void release(void* ref) {
      if (ref != nullptr) {
        expo::kolibri::getEnv()->DeleteGlobalRef(static_cast<jobject>(ref));
      }
    }

    void close(void* ref) {
      JNIEnv* env = expo::kolibri::getEnv();
      env->CallVoidMethod(static_cast<jobject>(ref), gClasses.close);
      env->ExceptionClear();
    }

    int32_t isClosedEntry(void* ref) {
      return isClosed(expo::kolibri::getEnv(), static_cast<jobject>(ref)) ? 1 : 0;
    }

    int32_t recordLayout(void* ref, const char* canonical, char** recorded) {
      JNIEnv* env = expo::kolibri::getEnv();
      if (isClosed(env, static_cast<jobject>(ref))) {
        return 1;
      }
      jstring text = env->NewStringUTF(canonical);
      auto other = static_cast<jstring>(env->CallObjectMethod(static_cast<jobject>(ref), gClasses.recordLayout, text));
      env->DeleteLocalRef(text);
      if (env->ExceptionCheck()) {
        env->ExceptionClear();
        if (recorded != nullptr) {
          *recorded = copyString("(the Kotlin side could not record a layout)");
        }
        return 2;
      }
      if (other == nullptr) {
        return 0;
      }
      if (recorded != nullptr) {
        *recorded = copyString(expo::kolibri::toStdString(env, other));
      }
      env->DeleteLocalRef(other);
      return 2;
    }

    const rex_buffer_api gApi = {
      .version = REX_BUFFER_API_VERSION,
      .size = sizeof(rex_buffer_api),
      .allocate = allocate,
      .adopt = adopt,
      .retain = retain,
      .release = release,
      .close = close,
      .is_closed = isClosedEntry,
      .record_layout = recordLayout,
    };
  } // namespace

  const rex_buffer_api* api() {
    return &gApi;
  }

  bool isClosed(JNIEnv* env, jobject buffer) {
    return env->GetBooleanField(buffer, gClasses.closed) != JNI_FALSE;
  }

  int32_t adoptOn(JNIEnv* env, jobject object, rex_buffer_ref* out, rex_error** error) {
    if (object == nullptr) {
      setError(error, "ERR_REX_NULL", "a RexBuffer was null");
      return -1;
    }
    if (isClosed(env, object)) {
      setError(error, "ERR_REX_BUFFER_CLOSED", "the buffer is closed: it can no longer be handed over");
      return -1;
    }
    jobject io = env->GetObjectField(object, gClasses.io);
    auto* data = static_cast<uint8_t*>(env->GetDirectBufferAddress(io));
    const jlong len = env->GetDirectBufferCapacity(io);
    env->DeleteLocalRef(io);
    if (data == nullptr && len != 0) {
      setError(error, "ERR_REX_BUFFER_NOT_DIRECT", "the buffer's memory is not a direct ByteBuffer");
      return -1;
    }
    if (reinterpret_cast<uintptr_t>(data) % 8 != 0) {
      setError(error, "ERR_REX_BUFFER_MISALIGNED", "the buffer's memory is not 8-byte aligned");
      return -1;
    }
    out->ref = env->NewGlobalRef(object);
    out->data = data;
    out->len = len;
    return 0;
  }

  bool registerNatives(JNIEnv* env) {
    Classes& c = gClasses;
    jclass buffer = env->FindClass("dev/improve/rex/RexBuffer");
    jclass helper = env->FindClass("io/github/expo/modules/v2/errors/ThrowableHelper");
    if (buffer == nullptr || helper == nullptr) {
      return false;
    }
    c.buffer = static_cast<jclass>(env->NewGlobalRef(buffer));
    c.throwableHelper = static_cast<jclass>(env->NewGlobalRef(helper));
    env->DeleteLocalRef(buffer);
    env->DeleteLocalRef(helper);
    c.allocate = env->GetStaticMethodID(c.buffer, "allocate", "(I)Ldev/improve/rex/RexBuffer;");
    c.close = env->GetMethodID(c.buffer, "close", "()V");
    c.recordLayout = env->GetMethodID(c.buffer, "recordLayout", "(Ljava/lang/String;)Ljava/lang/String;");
    c.io = env->GetFieldID(c.buffer, "io", "Ljava/nio/ByteBuffer;");
    c.closed = env->GetFieldID(c.buffer, "closed", "Z");
    c.describe = env->GetStaticMethodID(c.throwableHelper, "describe", "(Ljava/lang/Throwable;)[Ljava/lang/String;");
    return !env->ExceptionCheck();
  }
} // namespace rex::android::buffers
