#include "Registry.h"

#include <map>
#include <mutex>

namespace {
std::mutex lock;
std::map<std::string, const RexJsModule*> modules;
bool sealed = false;
}  // namespace

extern "C" size_t rex_js_register(const RexJsModule* const* descriptors, size_t count) try {
  std::lock_guard guard(lock);
  auto next = modules;
  for (size_t i = 0; i < count; ++i) {
    const auto* m = descriptors[i];
    if (!m || m->size < sizeof(RexJsModule) || m->version != REX_JS_VERSION) return SIZE_MAX;
    if (!next.emplace(rex::js::text(m->name), m).second) return i;
  }
  if (sealed) return SIZE_MAX;
  modules.swap(next);
  return count;
} catch (...) {
  return SIZE_MAX;
}

namespace rex::js {
const RexJsModule* find(const std::string& name) {
  std::lock_guard guard(lock);
  sealed = true;
  auto it = modules.find(name);
  return it == modules.end() ? nullptr : it->second;
}

std::vector<std::string> names() {
  std::lock_guard guard(lock);
  sealed = true;
  std::vector<std::string> result;
  for (const auto& [name, _] : modules) result.push_back(name);
  return result;
}
}  // namespace rex::js
