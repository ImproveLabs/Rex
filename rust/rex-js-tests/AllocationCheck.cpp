#include <jsi/jsi.h>

#include <cstdlib>
#include <new>
#include <stdexcept>

extern "C" size_t rust_allocations();

namespace {
thread_local size_t allocations = 0;
}

void* operator new(size_t size) {
  ++allocations;
  if (auto* ptr = std::malloc(size ? size : 1)) return ptr;
  throw std::bad_alloc();
}
void operator delete(void* ptr) noexcept { std::free(ptr); }
void operator delete(void* ptr, size_t) noexcept { std::free(ptr); }

void checkAllocations(facebook::jsi::Runtime& rt, const facebook::jsi::Object& modules) {
  using namespace facebook::jsi;
  auto fn = modules.getPropertyAsObject(rt, "Check").getPropertyAsFunction(rt, "select");
  // Invoke the actual host function with the same inputs as the bytecode test. Exclude
  // JSI lookup and any VM allocations outside the call boundary.
  auto& select = fn.getHostFunction(rt);
  Value args[]{true, 2.0, 3.0};
  auto cpp = allocations;
  auto rust = rust_allocations();
  for (int i = 0; i < 1000; ++i) {
    auto result = select(rt, Value::undefined(), args, 3);
    if (result.asNumber() != 2) throw std::runtime_error("unexpected numeric result");
  }
  if (cpp != allocations || rust != rust_allocations()) throw std::runtime_error("scalar calls allocated");
}
