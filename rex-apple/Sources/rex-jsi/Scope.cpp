#include "Scope.h"
#include "Registry.h"
namespace rex::js {
using namespace facebook::jsi;
void Scope::close() {
  if (std::exchange(closed, true)) return;
  queue->close();
  listeners.clear();
  for (auto& [id, p] : promises) p.detach(rt);
  promises.clear();
  promiseConstructor.reset();
  for (auto& [ptr, w] : wrappers)
    if (auto state = w.state.lock()) state->object.reset();
  wrappers.clear();
  prototypes.clear();
  keys = Keys();
  report = {};
}
Function Scope::function(const RexJsMember* member) {
  return Function::createFromHostFunction(
      rt, PropNameID::forUtf8(rt, text(member->name)), member->arity,
      [member, owner = shared_from_this()](Runtime& runtime, const Value& receiver, const Value* args,
                                           size_t n) {
        if (owner->closed) throw JSError(runtime, "Rex runtime closed");
        RexJsCall call(runtime, owner->keys, *owner, args, n);
        call.receiver = &receiver;
        if (member->flags & 1) return owner->begin(member, call);
        auto result = member->invoke(&api, &call);
        if (call.exception) std::rethrow_exception(call.exception);
        if (!result) throw JSError(runtime, "incompatible Rex JS table");
        return Value(runtime, value(result));
      });
}
void Scope::deliver(Event& event) {
  if (!event.job.run) {
    listeners.erase(event.id);
    return;
  }
  if (!event.listener && !promises.count(event.id)) return;
  RexJsCall call(rt, keys, *this, nullptr, 0);
  call.target = event.id;
  call.method = event.method;
  auto job = std::exchange(event.job, {});
  try {
    auto result = job.run(job.payload.data, &api, &call);
    if (call.exception) std::rethrow_exception(call.exception);
    if (!result) throw JSError(rt, "invalid Rex result");
    if (!event.listener) settle(event.id, value(result), false);
  } catch (const JSError& e) {
    fail(event, e);
  } catch (const std::exception& e) {
    // An engine or host failure is not a JSError. The events behind this one still have to arrive.
    fail(event, JSError(rt, e.what()));
  }
}
void Scope::fail(const Event& event, const JSError& error) {
  if (!event.listener)
    settle(event.id, error.value(), true);
  else if (report)
    report(rt, error);
}
}  // namespace rex::js
