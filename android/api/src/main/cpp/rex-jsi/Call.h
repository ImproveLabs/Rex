#pragma once
#include <deque>
#include <exception>
#include <optional>

#include "Keys.h"

// Argument pointers already live through the call. Keep temporaries stable as the tree grows.
// Scalar calls need only the inline storage. No runtime handles escape this frame.
struct RexJsCall {
  using Value = facebook::jsi::Value;
  facebook::jsi::Runtime& rt;
  rex::js::Keys& keys;
  const Value* args;
  size_t count;
  std::exception_ptr exception;
  std::string scratch;

  RexJsCall(facebook::jsi::Runtime& rt, rex::js::Keys& keys, const Value* args, size_t count)
      : rt(rt), keys(keys), args(args), count(count) {}
  ~RexJsCall() {
    while (used) std::destroy_at(slot(--used));
  }

  RexJsHandle keep(Value value) {
    if (used < capacity) {
      return std::construct_at(slot(used++), std::move(value));
    }
    if (!overflow) overflow.emplace();
    return &overflow->emplace_back(std::move(value));
  }

 private:
  static constexpr size_t capacity = 24;
  size_t used = 0;
  alignas(Value) std::byte storage[capacity][sizeof(Value)];
  Value* slot(size_t index) { return reinterpret_cast<Value*>(storage[index]); }
  std::optional<std::deque<Value>> overflow;
};

namespace rex::js {
inline const facebook::jsi::Value& value(RexJsHandle h) {
  return *static_cast<const facebook::jsi::Value*>(h);
}
extern const RexJsApi api;
}  // namespace rex::js
