#pragma once
#include "Call.h"
#include "Queue.h"
#include <unordered_map>
namespace rex::js {
namespace jsi = facebook::jsi;
using Owned = std::unique_ptr<void, void (*)(void*)>;
inline Owned take(RexJsOwned data) { return {data.data, data.release}; }
struct State : jsi::NativeState {
  const RexJsModule* type;
  Owned object;
  State(const RexJsModule* type, Owned object) : type(type), object(std::move(object)) {}
};
struct Wrapper {
  jsi::WeakObject weak;
  std::weak_ptr<State> state;
};
struct Callback {
  std::optional<jsi::Object> receiver;
  std::vector<jsi::Function> methods;
};
struct Deferred {
  std::optional<jsi::Function> resolve, reject;
  std::optional<jsi::Object> signal;
  std::optional<jsi::Function> handler;
  Owned cancel{nullptr, nullptr};
  void detach(jsi::Runtime&);
};

// JS thread only. close breaks all edges back into the engine before
// invalidation.
struct Scope : std::enable_shared_from_this<Scope> {
  explicit Scope(jsi::Runtime& rt) : rt(rt) {}
  jsi::Runtime& rt;
  Keys keys;
  std::shared_ptr<Queue> queue = std::make_shared<Queue>();
  decltype(Host::report) report;
  bool closed = false;
  uint64_t next = 1;
  // The Promise constructor calls its executor synchronously. Reuse one function
  // per runtime instead of allocating a host function for each invocation.
  uint64_t constructing = 0;
  std::optional<jsi::Function> promiseConstructor, executor;
  std::unordered_map<uint64_t, Callback> listeners;
  std::unordered_map<uint64_t, Deferred> promises;
  std::unordered_map<void*, Wrapper> wrappers;
  size_t sweepAt = 64;
  std::unordered_map<const RexJsModule*, jsi::Object> prototypes;
  std::unordered_map<std::string, std::vector<std::string>> expected;
  void close();
  void deliver(Event&);
  jsi::Function function(const RexJsMember*);
  jsi::Value begin(const RexJsMember*, RexJsCall&);
  void settle(uint64_t, const jsi::Value&, bool);
  void abort(uint64_t);
  void expect(const jsi::Object&);
  jsi::Object& prototype(const RexJsModule*);
};
RexJsHandle wrap(RexJsCall*, const RexJsModule*, RexJsOwned);
void* unwrap(RexJsCall*, RexJsHandle, const RexJsModule*, bool*);
void* listen(RexJsCall*, RexJsHandle, const RexJsSpan*, size_t);
bool notify(RexJsCall*, const RexJsHandle*, size_t);
void* start(RexJsCall*, RexJsOwned);
}  // namespace rex::js
