#pragma once
#include "Host.h"
#include "rexc_js.h"
#include <mutex>
#include <utility>
#include <vector>
namespace rexc::js {
struct Scope;
struct Event {
  uint64_t id;
  bool listener;
  uint32_t method;
  RexcJsJob job;
  Event(uint64_t id, bool listener, uint32_t method, RexcJsJob job)
      : id(id), listener(listener), method(method), job(job) {}
  Event(Event&& other) noexcept
      : Event(other.id, other.listener, other.method, std::exchange(other.job, {})) {}
  ~Event() {
    if (job.run) job.payload.release(job.payload.data);
  }
};

// Tickets held on foreign threads must never keep JS handles alive.
struct Queue {
  std::weak_ptr<Scope> scope;
  decltype(Host::post) schedule;
  void push(Event);
  void close();

 private:
  friend struct Inspect;
  std::mutex mutex;
  std::vector<Event> pending;
  bool closed = false;
  void drain(Scope&);
};
struct Ticket {
  std::shared_ptr<Queue> queue;
  uint64_t id;
  bool listener;
};
void post(void*, uint32_t, RexcJsJob) noexcept;
void release(void*) noexcept;
}  // namespace rexc::js
