#pragma once
#include <deque>
#include <exception>
#include <optional>

#include "Keys.h"

namespace rex::js {
struct Scope;
}
// Argument pointers already live through the call. Keep temporaries stable as
// the tree grows. Scalar calls need only the inline storage. No runtime handles
// escape this frame.
struct RexJsCall {
  using Value = facebook::jsi::Value;
  facebook::jsi::Runtime &rt;
  rex::js::Keys &keys;
  rex::js::Scope &scope;
  const Value *receiver = nullptr;
  uint64_t target = 0;
  uint32_t method = 0;
  const Value *args;
  size_t count;
  std::exception_ptr exception;
  std::string scratch;
  std::u16string wide;

  RexJsCall(facebook::jsi::Runtime &rt, rex::js::Keys &keys,
            rex::js::Scope &scope, const Value *args, size_t count)
      : rt(rt), keys(keys), scope(scope), args(args), count(count) {}

  RexJsHandle keep(Value value) {
    if (!first)
      return &first.emplace(std::move(value));
    if (!overflow)
      overflow.emplace();
    return &overflow->emplace_back(std::move(value));
  }

private:
  std::optional<Value> first;
  std::optional<std::deque<Value>> overflow;
};

namespace rex::js {
inline const facebook::jsi::Value &value(RexJsHandle h) {
  return *static_cast<const facebook::jsi::Value *>(h);
}
extern const RexJsApi api;
} // namespace rex::js
