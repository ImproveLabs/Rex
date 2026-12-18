#include "Registry.h"

#include <map>
#include <mutex>

namespace {
// Objective-C +load may register modules before C++ global constructors run.
struct Registry {
  std::mutex lock;
  std::map<std::string, const RexcJsModule*> modules;
  bool sealed = false;
};

Registry& registry() {
  static Registry instance;
  return instance;
}
}  // namespace

extern "C" size_t rexc_js_register(const RexcJsModule* const* descriptors, size_t count) try {
  auto& [lock, modules, sealed] = registry();
  std::lock_guard guard(lock);
  auto next = modules;
  for (size_t i = 0; i < count; ++i) {
    const auto* m = descriptors[i];
    if (!m || m->size < sizeof(RexcJsModule) || m->version != REXC_JS_VERSION) return SIZE_MAX;
    if (!next.emplace(rexc::js::text(m->name), m).second) return i;
  }
  if (sealed) return SIZE_MAX;
  modules.swap(next);
  return count;
} catch (...) {
  return SIZE_MAX;
}

namespace rexc::js {
const RexcJsModule* find(const std::string& name) {
  auto& [lock, modules, sealed] = registry();
  std::lock_guard guard(lock);
  sealed = true;
  auto it = modules.find(name);
  return it == modules.end() ? nullptr : it->second;
}

std::vector<std::string> names() {
  auto& [lock, modules, sealed] = registry();
  std::lock_guard guard(lock);
  sealed = true;
  std::vector<std::string> result;
  for (const auto& [name, _] : modules) result.push_back(name);
  return result;
}
}  // namespace rexc::js
