// Standalone executable ONLY. This Hermes AAR wraps the entire native
// finalizer loop in fbjni::ThreadScope. There is no JVM in this process and
// no finalizer accesses Java. Supply the no-attachment scope in the executable,
// leaving the actual Hermes finalizer loop and shutdown/join intact.
#include <fbjni/fbjni.h>
namespace facebook::jni {
ThreadScope::ThreadScope() : thisAttached_(false), data_{} {}
ThreadScope::~ThreadScope() = default;
}  // namespace facebook::jni
