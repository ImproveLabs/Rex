#include "Scope.h"
namespace rex::js {
using namespace facebook::jsi;
void Deferred::detach(Runtime& rt) {
  cancel.reset();
  if (handler) {
    try {
      signal->getPropertyAsFunction(rt, "removeEventListener").callWithThis(rt, *signal, "abort", *handler);
    } catch (const JSError&) { /* A broken signal cannot prevent teardown. */
    }
  }
}
void Scope::settle(uint64_t id, const Value& v, bool reject) {
  auto node = promises.extract(id);
  if (node.empty()) return;
  auto& p = node.mapped();
  p.detach(rt);
  (reject ? p.reject : p.resolve)->call(rt, v);
}
void Scope::abort(uint64_t id) {
  if (closed || !promises.count(id)) return;
  try {
    auto reason = promises.at(id).signal->getProperty(rt, "reason");
    if (reason.isUndefined()) {
      reason = rt.global().getPropertyAsFunction(rt, "Error").callAsConstructor(rt, "Aborted");
      reason.asObject(rt).setProperty(rt, "name", "AbortError");
    }
    settle(id, reason, true);
  } catch (const JSError& e) {
    settle(id, e.value(), true);
  }
}
Value Scope::begin(const RexJsMember* member, RexJsCall& call) {
  auto id = call.target = next++;
  if (!executor) {
    promiseConstructor.emplace(rt.global().getPropertyAsFunction(rt, "Promise"));
    executor.emplace(Function::createFromHostFunction(
        rt, PropNameID::forAscii(rt, "deferred"), 2,
        [weak = weak_from_this()](Runtime& rt, const Value&, const Value* args, size_t n) {
          if (auto s = weak.lock(); s && !s->closed && s->constructing && n >= 2) {
            auto& deferred = s->promises.at(s->constructing);
            deferred.resolve.emplace(args[0].asObject(rt).asFunction(rt));
            deferred.reject.emplace(args[1].asObject(rt).asFunction(rt));
          }
          return Value::undefined();
        }));
  }
  // With no signal to inspect, let the worker poll while JSI constructs
  // the promise. Delivery always waits for a later JavaScript turn.
  auto& deferred = promises.try_emplace(id).first->second;
  const bool options = call.count > member->arity && !call.args[member->arity].isUndefined();
  auto result = !options && queue->schedule ? member->invoke(&api, &call) : nullptr;
  auto previous = std::exchange(constructing, id);
  Value promise;
  try {
    promise = promiseConstructor->callAsConstructor(rt, *executor);
  } catch (...) {
    constructing = previous;
    promises.erase(id);
    throw;
  }
  constructing = previous;
  if (!deferred.resolve || !deferred.reject) {
    promises.erase(id);
    throw JSError(rt, "Promise did not initialize");
  }
  try {
    if (!queue->schedule) throw JSError(rt, "Rex host not attached");
    if (options) {
      auto input = call.args[member->arity].asObject(rt).getProperty(rt, "signal");
      if (!input.isUndefined()) {
        auto signal = input.asObject(rt);
        promises.at(id).signal.emplace(Value(rt, input).asObject(rt));
        if (signal.getProperty(rt, "aborted").asBool()) {
          abort(id);
          return promise;
        }
        auto handler = Function::createFromHostFunction(
            rt, PropNameID::forAscii(rt, "abort"), 0,
            [weak = weak_from_this(), id](Runtime&, const Value&, const Value*, size_t) {
              if (auto owner = weak.lock()) owner->abort(id);
              return Value::undefined();
            });
        promises.at(id).handler.emplace(Value(rt, handler).asObject(rt).asFunction(rt));
        signal.getPropertyAsFunction(rt, "addEventListener")
            .callWithThis(rt, signal, "abort", std::move(handler));
      }
    }
    if (promises.count(id)) {
      if (options) result = member->invoke(&api, &call);
      if (call.exception) std::rethrow_exception(call.exception);
      if (!result) throw JSError(rt, "invalid Rex future");
    }
  } catch (const JSError& e) {
    settle(id, e.value(), true);
  }
  return promise;
}
void* start(RexJsCall* c, RexJsOwned cancel) {
  auto owned = take(cancel);
  auto& s = c->scope;
  auto it = s.promises.find(c->target);
  if (it == s.promises.end()) return nullptr;
  it->second.cancel = std::move(owned);
  return new Ticket{s.queue, c->target, false};
}
}  // namespace rex::js
