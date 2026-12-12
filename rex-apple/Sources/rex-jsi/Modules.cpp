#include "Modules.h"

#include "Call.h"
#include "Registry.h"

namespace rex::js {
using namespace facebook::jsi;
std::optional<Object> Modules::get(Runtime& rt, const std::string& name) {
  const auto* descriptor = find(name);
  if (!descriptor) return std::nullopt;
  if (!keys_) keys_ = std::make_shared<Keys>();
  Object module(rt);
  module.setProperty(rt, "__rexFingerprint", String::createFromUtf8(rt, text(descriptor->fingerprint)));
  for (size_t i = 0; i < descriptor->count; ++i) {
    const auto* member = &descriptor->members[i];
    auto id = PropNameID::forUtf8(rt, text(member->name));
    auto fn = Function::createFromHostFunction(
        rt, id, member->arity,
        [member, keys = keys_](Runtime& runtime, const Value&, const Value* args, size_t count) {
          RexJsCall call(runtime, *keys, args, count);
          auto result = member->invoke(&api, &call);
          if (call.exception) std::rethrow_exception(call.exception);
          if (!result) throw JSError(runtime, "incompatible Rex JS table");
          return Value(runtime, value(result));
        });
    module.setProperty(rt, id, std::move(fn));
  }
  return module;
}
}  // namespace rex::js
