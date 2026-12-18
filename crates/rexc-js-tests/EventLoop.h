#pragma once
#include <atomic>
#include <condition_variable>
#include <functional>
#include <mutex>
#include <queue>

// The standalone host has no React scheduler. Sleep when idle; during a burst
// briefly check for work before paying the cost of a system wake-up.
class EventLoop {
  std::mutex mutex;
  std::condition_variable condition;
  std::queue<std::function<void()>> work;
  std::atomic<bool> ready = false;
  bool sleeping = false;

 public:
  void post(std::function<void()> task) {
    bool wake;
    {
      std::lock_guard lock(mutex);
      wake = sleeping;
      work.push(std::move(task));
      ready.store(true, std::memory_order_release);
    }
    if (wake) condition.notify_one();
  }
  bool runOne(bool wait) {
    if (wait)
      for (int i = 0; i < 4096 && !ready.load(std::memory_order_acquire); i++)
        std::atomic_signal_fence(std::memory_order_seq_cst);
    std::unique_lock lock(mutex);
    if (wait && work.empty()) {
      sleeping = true;
      condition.wait_for(lock, std::chrono::seconds(1), [&] { return !work.empty(); });
      sleeping = false;
    }
    if (work.empty()) return false;
    auto task = std::move(work.front());
    work.pop();
    ready.store(!work.empty(), std::memory_order_release);
    lock.unlock();
    task();
    return true;
  }
};
