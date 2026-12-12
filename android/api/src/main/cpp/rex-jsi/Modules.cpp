#include "Modules.h"
#include "Registry.h"
#include "Scope.h"
#include <cstdio>

namespace rex::js {
using namespace facebook::jsi;
void Modules::attach(Runtime &rt, Host host) {
  if (scope_)
    throw JSError(rt, "Rex already attached");
  scope_ = std::make_shared<Scope>(rt);
  scope_->report = std::move(host.report);
  scope_->queue->schedule = std::move(host.post);
  scope_->queue->scope = scope_;
}
void Modules::close(Runtime &rt) {
  if (scope_) {
    scope_->close();
    scope_.reset();
  }
}
std::optional<Object> Modules::get(Runtime &rt, const std::string &name) {
  const auto *descriptor = find(name);
  if (!descriptor)
    return std::nullopt;
  if (!scope_)
    attach(rt, {});
  Object module(rt);
  char hash[17];
  std::snprintf(hash, sizeof hash, "%016llx",
                static_cast<unsigned long long>(descriptor->fingerprint()));
  module.setProperty(rt, "__rexFingerprint", String::createFromAscii(rt, hash));
  module.setProperty(rt, "__rexExpect",
                     Function::createFromHostFunction(
                         rt, PropNameID::forAscii(rt, "__rexExpect"), 1,
                         [owner = scope_](Runtime &rt, const Value &,
                                          const Value *args, size_t n) {
                           if (n && !owner->closed)
                             owner->expect(args->asObject(rt));
                           return Value::undefined();
                         }));
  for (size_t i = 0; i < descriptor->count; ++i) {
    const auto *member = &descriptor->members[i];
    module.setProperty(rt, PropNameID::forUtf8(rt, text(member->name)),
                       scope_->function(member));
  }
  return module;
}
} // namespace rex::js
