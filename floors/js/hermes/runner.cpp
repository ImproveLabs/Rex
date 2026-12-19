// Hermes floors: the cheapest JSI mechanism for each operation, on the desktop Hermes
// that Expo's hermes-test-environment builds (the same engine the Rexc harness links).
// Installs `F` (host functions and objects) and runs a bytecode file, pumping an event
// loop shaped like crates/rexc-js-tests/EventLoop.h: spin briefly, then sleep.
#include <hermes/hermes.h>
#include <jsi/instrumentation.h>
#include <jsi/jsi.h>

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstring>
#include <fstream>
#include <functional>
#include <iostream>
#include <iterator>
#include <mutex>
#include <queue>
#include <thread>
#include <vector>

using namespace facebook::jsi;

namespace {
class Loop {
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
      for (int i = 0; i < 4096 && !ready.load(std::memory_order_acquire); i++) std::atomic_signal_fence(std::memory_order_seq_cst);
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

// A worker thread that completes jobs (adds one) and hands them back to the loop.
struct Worker {
  std::mutex mutex;
  std::condition_variable condition;
  std::vector<std::function<void()>> jobs;
  std::atomic<int> count = 0;
  bool sleeping = false;
  std::thread thread{[this] { run(); }};
  void submit(std::function<void()> job) {
    bool wake;
    {
      std::lock_guard lock(mutex);
      jobs.push_back(std::move(job));
      count.fetch_add(1, std::memory_order_release);
      wake = sleeping;
    }
    if (wake) condition.notify_one();
  }
  void run() {
    for (;;) {
      for (int i = 0; i < 20000 && count.load(std::memory_order_acquire) == 0; i++) {
#if defined(__aarch64__)
        __asm__ volatile("yield");
#elif defined(__x86_64__)
        __asm__ volatile("pause");
#else
        std::atomic_signal_fence(std::memory_order_seq_cst);
#endif
      }
      std::vector<std::function<void()>> list;
      {
        std::unique_lock lock(mutex);
        while (jobs.empty()) {
          sleeping = true;
          condition.wait(lock);
          sleeping = false;
        }
        list.swap(jobs);
        count.store(0);
      }
      for (auto& job : list) job();
    }
  }
};

char ASCII16[] = "abcdefghijklmnop";
char NONASCII_UTF8[] = "h\xc3\xa9llo w\xc3\xb6rld \xe6\x97\xa5\xe6\x9c\xac\xe8\xaa\x9e!";
char16_t NONASCII_UTF16[] = u"h\u00e9llo w\u00f6rld \u65e5\u672c\u8a9e!";
char ASCII1K[1024];
uint8_t SRC[65536];
alignas(16) uint8_t SCRATCH[1 << 20];

struct StaticBuffer : MutableBuffer {
  uint8_t* p;
  size_t n;
  StaticBuffer(uint8_t* p, size_t n) : p(p), n(n) {}
  size_t size() const override { return n; }
  uint8_t* data() override { return p; }
};
struct OwnedBuffer : MutableBuffer {
  std::vector<uint8_t> bytes;
  explicit OwnedBuffer(size_t n) : bytes(n) {}
  size_t size() const override { return bytes.size(); }
  uint8_t* data() override { return bytes.data(); }
};
struct Counter : NativeState {
  int32_t value;
  explicit Counter(int32_t v) : value(v) {}
};
struct Host : HostObject {
  int32_t value;
  std::shared_ptr<PropNameID> valueName;
  std::shared_ptr<Function> getFn;
  Host(int32_t v, std::shared_ptr<PropNameID> name, std::shared_ptr<Function> fn) : value(v), valueName(std::move(name)), getFn(std::move(fn)) {}
  Value get(Runtime& rt, const PropNameID& name) override {
    if (PropNameID::compare(rt, name, *valueName)) return Value(value);
    return Value(rt, *getFn);
  }
};
std::vector<int32_t> slots, freeSlots;

struct Floors {
  std::unique_ptr<facebook::hermes::HermesRuntime> runtime =
      facebook::hermes::makeHermesRuntime(::hermes::vm::RuntimeConfig::Builder().withMicrotaskQueue(true).build());
  Loop loop;
  Worker* worker = new Worker;  // leaked at exit: its thread never joins
  bool done = false, failed = false;
  std::vector<PropNameID> keys;
  std::shared_ptr<String> cachedA16, cachedU16, cachedA1K;
  std::shared_ptr<Function> factory4, factory10, promiseResolve, arrayBufferCtor, hostGet;
  std::shared_ptr<PropNameID> valueName;
  std::mutex outMutex;
  std::vector<std::pair<std::shared_ptr<Function>, int32_t>> completed;
  bool outSignaled = false;

  void install(Object& f, const char* name, unsigned params, HostFunctionType fn) {
    auto& rt = *runtime;
    f.setProperty(rt, name, Function::createFromHostFunction(rt, PropNameID::forAscii(rt, name), params, std::move(fn)));
  }

  Floors() {
    auto& rt = *runtime;
    for (int i = 0; i < 1024; i++) ASCII1K[i] = 'a' + i % 26;
    for (int i = 0; i < 65536; i++) SRC[i] = i * 7;
    const char* names[] = {"name", "tags", "active", "score", "a", "b", "c", "d", "e", "f", "g", "h", "i", "j"};
    for (auto n : names) keys.push_back(PropNameID::forAscii(rt, n));
    cachedA16 = std::make_shared<String>(String::createFromAscii(rt, ASCII16, 16));
    cachedU16 = std::make_shared<String>(String::createFromUtf8(rt, (const uint8_t*)NONASCII_UTF8, sizeof NONASCII_UTF8 - 1));
    cachedA1K = std::make_shared<String>(String::createFromAscii(rt, ASCII1K, 1024));
    auto global = rt.global();
    promiseResolve = std::make_shared<Function>(global.getPropertyAsObject(rt, "Promise").getPropertyAsFunction(rt, "resolve"));
    arrayBufferCtor = std::make_shared<Function>(global.getPropertyAsFunction(rt, "ArrayBuffer"));
    valueName = std::make_shared<PropNameID>(PropNameID::forAscii(rt, "value"));
    Object f(rt);
    auto start = std::chrono::steady_clock::now();
    install(global, "now", 0, [start](Runtime&, const Value&, const Value*, size_t) {
      return Value(std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count());
    });
    install(global, "log", 1, [](Runtime& rt, const Value&, const Value* a, size_t) {
      std::cout << a[0].toString(rt).utf8(rt) << std::endl;
      return Value::undefined();
    });
    install(global, "finish", 1, [this](Runtime&, const Value&, const Value* a, size_t) {
      done = true;
      failed = a[0].getBool();
      return Value::undefined();
    });
    install(global, "gcNow", 0, [this](Runtime&, const Value&, const Value*, size_t) {
      runtime->instrumentation().collectGarbage("floors");
      return Value::undefined();
    });
    install(global, "heapAllocatedBytes", 0, [this](Runtime&, const Value&, const Value*, size_t) {
      auto info = runtime->instrumentation().getHeapInfo(false);
      auto it = info.find("hermes_totalAllocatedBytes");
      if (it == info.end()) it = info.find("hermes_allocatedBytes");
      return Value(it != info.end() ? double(it->second) : -1.0);
    });
    f.setProperty(rt, "scratch", ArrayBuffer(rt, std::make_shared<StaticBuffer>(SCRATCH, sizeof SCRATCH)));

    // 1. sync calls
    install(f, "noop", 0, [](Runtime&, const Value&, const Value*, size_t) { return Value::undefined(); });
    install(f, "add", 2, [](Runtime&, const Value&, const Value* a, size_t) {
      return Value(int(a[0].getNumber()) + int(a[1].getNumber()));
    });
    install(f, "addF64", 2, [](Runtime&, const Value&, const Value* a, size_t) { return Value(a[0].getNumber() + a[1].getNumber()); });

    // 2. strings out
    install(f, "outAscii16", 0, [](Runtime& rt, const Value&, const Value*, size_t) { return String::createFromAscii(rt, ASCII16, 16); });
    install(f, "outAscii1k", 0, [](Runtime& rt, const Value&, const Value*, size_t) { return String::createFromAscii(rt, ASCII1K, 1024); });
    install(f, "outUtf8a16", 0, [](Runtime& rt, const Value&, const Value*, size_t) { return String::createFromUtf8(rt, (const uint8_t*)ASCII16, 16); });
    install(f, "outUtf8u16", 0, [](Runtime& rt, const Value&, const Value*, size_t) {
      return String::createFromUtf8(rt, (const uint8_t*)NONASCII_UTF8, sizeof NONASCII_UTF8 - 1);
    });
    install(f, "outUtf8a1k", 0, [](Runtime& rt, const Value&, const Value*, size_t) { return String::createFromUtf8(rt, (const uint8_t*)ASCII1K, 1024); });
    install(f, "outUtf16u16", 0, [](Runtime& rt, const Value&, const Value*, size_t) { return String::createFromUtf16(rt, NONASCII_UTF16, 16); });
    install(f, "outCachedA16", 0, [this](Runtime& rt, const Value&, const Value*, size_t) { return Value(rt, *cachedA16); });
    install(f, "outCachedU16", 0, [this](Runtime& rt, const Value&, const Value*, size_t) { return Value(rt, *cachedU16); });
    install(f, "outCachedA1k", 0, [this](Runtime& rt, const Value&, const Value*, size_t) { return Value(rt, *cachedA1K); });
    install(f, "outScratchA16", 0, [](Runtime&, const Value&, const Value*, size_t) { memcpy(SCRATCH, ASCII16, 16); return Value(16); });
    install(f, "outScratchA1k", 0, [](Runtime&, const Value&, const Value*, size_t) { memcpy(SCRATCH, ASCII1K, 1024); return Value(1024); });
    // strings in
    install(f, "inUtf8", 1, [](Runtime& rt, const Value&, const Value* a, size_t) {
      std::string s = a[0].getString(rt).utf8(rt);
      return Value(int(s.size()) + s[0]);
    });
    install(f, "inUtf16", 1, [](Runtime& rt, const Value&, const Value* a, size_t) {
      std::u16string s = a[0].getString(rt).utf16(rt);
      return Value(int(s.size()) + s[0]);
    });
    install(f, "inStringData", 1, [](Runtime& rt, const Value&, const Value* a, size_t) {
      struct Ctx { size_t n = 0; int first = -1; } ctx;
      rt.getStringData(a[0].getString(rt), &ctx, [](void* c, bool ascii, const void* data, size_t num) {
        auto* x = static_cast<Ctx*>(c);
        if (x->first < 0 && num) x->first = ascii ? ((const char*)data)[0] : ((const char16_t*)data)[0];
        x->n += num;
      });
      return Value(int(ctx.n) + ctx.first);
    });
    install(f, "inScratch", 1, [](Runtime&, const Value&, const Value* a, size_t) {
      int n = int(a[0].getNumber());
      return Value(n + SCRATCH[0] + SCRATCH[n - 1]);
    });
    install(f, "echoUtf8", 1, [](Runtime& rt, const Value&, const Value* a, size_t) {
      std::string s = a[0].getString(rt).utf8(rt);
      return String::createFromUtf8(rt, (const uint8_t*)s.data(), s.size());
    });
    // Echo through getStringData into a stack buffer: no std::string allocation.
    install(f, "echoStringData", 1, [](Runtime& rt, const Value&, const Value* a, size_t) {
      struct Ctx { char16_t buf[2048]; char ascii[4096]; size_t n = 0; bool allAscii = true; } ctx;
      rt.getStringData(a[0].getString(rt), &ctx, [](void* c, bool ascii, const void* data, size_t num) {
        auto* x = static_cast<Ctx*>(c);
        if (ascii && x->allAscii) memcpy(x->ascii + x->n, data, num);
        else {
          if (x->allAscii) {
            for (size_t i = 0; i < x->n; i++) x->buf[i] = x->ascii[i];
            x->allAscii = false;
          }
          if (ascii) for (size_t i = 0; i < num; i++) x->buf[x->n + i] = ((const char*)data)[i];
          else memcpy(x->buf + x->n, data, num * 2);
        }
        x->n += num;
      });
      if (ctx.allAscii) return String::createFromAscii(rt, ctx.ascii, ctx.n);
      return String::createFromUtf16(rt, ctx.buf, ctx.n);
    });

    // 3. bytes
    install(f, "bytesCopy", 1, [this](Runtime& rt, const Value&, const Value* a, size_t) {
      int n = int(a[0].getNumber());
      Object ab = arrayBufferCtor->callAsConstructor(rt, n).getObject(rt);
      memcpy(ab.getArrayBuffer(rt).data(rt), SRC, n);
      return Value(std::move(ab));
    });
    install(f, "bytesOwned", 1, [](Runtime& rt, const Value&, const Value* a, size_t) {
      int n = int(a[0].getNumber());
      auto buf = std::make_shared<OwnedBuffer>(n);
      memcpy(buf->data(), SRC, n);
      return ArrayBuffer(rt, std::move(buf));
    });
    install(f, "bytesExternal", 1, [](Runtime& rt, const Value&, const Value* a, size_t) {
      return ArrayBuffer(rt, std::make_shared<StaticBuffer>(SRC, size_t(a[0].getNumber())));
    });
    install(f, "bytesScratch", 1, [](Runtime&, const Value&, const Value* a, size_t) {
      int n = int(a[0].getNumber());
      memcpy(SCRATCH, SRC, n);
      return Value(n);
    });
    install(f, "bytesIn", 1, [](Runtime& rt, const Value&, const Value* a, size_t) {
      ArrayBuffer ab = a[0].getObject(rt).getArrayBuffer(rt);
      size_t n = ab.size(rt);
      return Value(int(n) + ab.data(rt)[0]);
    });
    install(f, "bytesInCopy", 1, [](Runtime& rt, const Value&, const Value* a, size_t) {
      static uint8_t dst[65536];
      ArrayBuffer ab = a[0].getObject(rt).getArrayBuffer(rt);
      size_t n = ab.size(rt);
      memcpy(dst, ab.data(rt), n);
      return Value(int(n) + dst[0]);
    });

    // 4. records
    auto tags = [](Runtime& rt) { return Array::createWithElements(rt, String::createFromAscii(rt, "a", 1), String::createFromAscii(rt, "bb", 2)); };
    install(f, "rec4Names", 0, [tags](Runtime& rt, const Value&, const Value*, size_t) {
      Object o(rt);
      o.setProperty(rt, "name", String::createFromAscii(rt, "river", 5));
      o.setProperty(rt, "tags", tags(rt));
      o.setProperty(rt, "active", true);
      o.setProperty(rt, "score", 2.5);
      return o;
    });
    install(f, "rec4Keys", 0, [this, tags](Runtime& rt, const Value&, const Value*, size_t) {
      Object o(rt);
      o.setProperty(rt, keys[0], String::createFromAscii(rt, "river", 5));
      o.setProperty(rt, keys[1], tags(rt));
      o.setProperty(rt, keys[2], true);
      o.setProperty(rt, keys[3], 2.5);
      return o;
    });
    install(f, "rec4Factory", 0, [this, tags](Runtime& rt, const Value&, const Value*, size_t) {
      return factory4->call(rt, String::createFromAscii(rt, "river", 5), tags(rt), true, 2.5);
    });
    install(f, "rec4Scratch", 0, [](Runtime&, const Value&, const Value*, size_t) {
      uint8_t* p = SCRATCH;
      *p++ = 5, memcpy(p, "river", 5), p += 5;
      *p++ = 2, *p++ = 1, *p++ = 'a', *p++ = 2, *p++ = 'b', *p++ = 'b', *p++ = 1;
      double s = 2.5;
      memcpy(SCRATCH + 16, &s, 8);
      return Value::undefined();
    });
    static const double V10[10] = {1, 2, 3.5, 4, 5, 6.25, 7, 1, 0, 1};
    install(f, "rec10Names", 0, [](Runtime& rt, const Value&, const Value*, size_t) {
      static const char* n[10] = {"a", "b", "c", "d", "e", "f", "g", "h", "i", "j"};
      Object o(rt);
      for (int i = 0; i < 7; i++) o.setProperty(rt, n[i], V10[i]);
      for (int i = 7; i < 10; i++) o.setProperty(rt, n[i], V10[i] != 0);
      return o;
    });
    install(f, "rec10Keys", 0, [this](Runtime& rt, const Value&, const Value*, size_t) {
      Object o(rt);
      for (int i = 0; i < 7; i++) o.setProperty(rt, keys[4 + i], V10[i]);
      for (int i = 7; i < 10; i++) o.setProperty(rt, keys[4 + i], V10[i] != 0);
      return o;
    });
    install(f, "rec10Factory", 0, [this](Runtime& rt, const Value&, const Value*, size_t) {
      Value v[10];
      for (int i = 0; i < 7; i++) v[i] = Value(V10[i]);
      for (int i = 7; i < 10; i++) v[i] = Value(V10[i] != 0);
      return factory10->call(rt, static_cast<const Value*>(v), size_t(10));
    });
    install(f, "rec10Scratch", 0, [](Runtime&, const Value&, const Value*, size_t) {
      memcpy(SCRATCH, V10, sizeof V10);
      return Value::undefined();
    });
    install(f, "setFactories", 2, [this](Runtime& rt, const Value&, const Value* a, size_t) {
      factory4 = std::make_shared<Function>(a[0].getObject(rt).getFunction(rt));
      factory10 = std::make_shared<Function>(a[1].getObject(rt).getFunction(rt));
      return Value::undefined();
    });
    auto read4 = [](Runtime& rt, const Value& name, const Value& tagv, const Value& active, const Value& score) {
      int sum = int(name.getString(rt).utf8(rt).size());
      Array t = tagv.getObject(rt).getArray(rt);
      size_t n = t.size(rt);
      for (size_t i = 0; i < n; i++) sum += int(t.getValueAtIndex(rt, i).getString(rt).utf8(rt).size());
      if (score.isNumber()) sum += int(score.getNumber());
      return Value(sum + active.getBool());
    };
    install(f, "read4Names", 1, [read4](Runtime& rt, const Value&, const Value* a, size_t) {
      Object o = a[0].getObject(rt);
      return read4(rt, o.getProperty(rt, "name"), o.getProperty(rt, "tags"), o.getProperty(rt, "active"), o.getProperty(rt, "score"));
    });
    install(f, "read4Keys", 1, [this, read4](Runtime& rt, const Value&, const Value* a, size_t) {
      Object o = a[0].getObject(rt);
      return read4(rt, o.getProperty(rt, keys[0]), o.getProperty(rt, keys[1]), o.getProperty(rt, keys[2]), o.getProperty(rt, keys[3]));
    });
    install(f, "read4Args", 4, [read4](Runtime& rt, const Value&, const Value* a, size_t) { return read4(rt, a[0], a[1], a[2], a[3]); });
    install(f, "read10Names", 1, [](Runtime& rt, const Value&, const Value* a, size_t) {
      static const char* n[10] = {"a", "b", "c", "d", "e", "f", "g", "h", "i", "j"};
      Object o = a[0].getObject(rt);
      double s = 0;
      for (int i = 0; i < 7; i++) s += o.getProperty(rt, n[i]).getNumber();
      for (int i = 7; i < 10; i++) s += o.getProperty(rt, n[i]).getBool();
      return Value(int(s));
    });
    install(f, "read10Keys", 1, [this](Runtime& rt, const Value&, const Value* a, size_t) {
      Object o = a[0].getObject(rt);
      double s = 0;
      for (int i = 0; i < 7; i++) s += o.getProperty(rt, keys[4 + i]).getNumber();
      for (int i = 7; i < 10; i++) s += o.getProperty(rt, keys[4 + i]).getBool();
      return Value(int(s));
    });
    install(f, "read10Args", 10, [](Runtime&, const Value&, const Value* a, size_t) {
      double s = 0;
      for (int i = 0; i < 7; i++) s += a[i].getNumber();
      for (int i = 7; i < 10; i++) s += a[i].getBool();
      return Value(int(s));
    });
    install(f, "read10Scratch", 0, [](Runtime&, const Value&, const Value*, size_t) {
      double* d = reinterpret_cast<double*>(SCRATCH);
      double s = 0;
      for (int i = 0; i < 10; i++) s += d[i];
      return Value(int(s));
    });

    // 5. async: JS makes the promise; the worker completes; the loop resolves.
    install(f, "asyncEach", 2, [this](Runtime& rt, const Value&, const Value* a, size_t) {
      auto resolve = std::make_shared<Function>(a[1].getObject(rt).getFunction(rt));
      int v = int(a[0].getNumber());
      worker->submit([this, resolve, v] {
        loop.post([this, resolve, v] { resolve->call(*runtime, v + 1); });
      });
      return Value::undefined();
    });
    install(f, "asyncBatch", 2, [this](Runtime& rt, const Value&, const Value* a, size_t) {
      auto resolve = std::make_shared<Function>(a[1].getObject(rt).getFunction(rt));
      int v = int(a[0].getNumber());
      worker->submit([this, resolve, v] {
        bool signal;
        {
          std::lock_guard lock(outMutex);
          completed.emplace_back(resolve, v + 1);
          signal = !outSignaled;
          outSignaled = true;
        }
        if (signal)
          loop.post([this] {
            std::vector<std::pair<std::shared_ptr<Function>, int32_t>> list;
            {
              std::lock_guard lock(outMutex);
              list.swap(completed);
              outSignaled = false;
            }
            for (auto& [fn, value] : list) fn->call(*runtime, value);
          });
      });
      return Value::undefined();
    });
    install(f, "readyPromise", 1, [this](Runtime& rt, const Value&, const Value* a, size_t) { return promiseResolve->call(rt, a[0]); });

    // 6. events: mode 0 a loop task per event, 1 one task per batch calling per event,
    // 2 one task per batch with payloads in the shared Int32Array and one JS call per batch.
    install(f, "events", 3, [this](Runtime& rt, const Value&, const Value* a, size_t) {
      auto listener = std::make_shared<Function>(a[0].getObject(rt).getFunction(rt));
      int n = int(a[1].getNumber()), mode = int(a[2].getNumber());
      std::thread([this, listener, n, mode] {
        struct Batch {
          std::mutex m;
          std::vector<int32_t> items;
          bool signaled = false;
        };
        auto batch = std::make_shared<Batch>();
        for (int i = 0; i < n; i++) {
          if (mode == 0) {
            loop.post([this, listener, i] { listener->call(*runtime, i); });
            continue;
          }
          bool signal;
          {
            std::lock_guard lock(batch->m);
            batch->items.push_back(i);
            signal = !batch->signaled;
            batch->signaled = true;
          }
          if (signal)
            loop.post([this, listener, batch, mode] {
              std::vector<int32_t> list;
              {
                std::lock_guard lock(batch->m);
                list.swap(batch->items);
                batch->signaled = false;
              }
              auto& rt = *runtime;
              if (mode == 1) {
                for (int32_t v : list) listener->call(rt, v);
              } else {
                for (size_t off = 0; off < list.size();) {
                  size_t chunk = std::min(list.size() - off, sizeof SCRATCH / 4);
                  memcpy(SCRATCH, list.data() + off, chunk * 4);
                  listener->call(rt, int(chunk));
                  off += chunk;
                }
              }
            });
        }
      }).detach();
      return Value::undefined();
    });

    // 7. closures
    install(f, "callN", 2, [](Runtime& rt, const Value&, const Value* a, size_t) {
      Function fn = a[0].getObject(rt).getFunction(rt);
      int n = int(a[1].getNumber()), s = 0;
      for (int i = 0; i < n; i++) s += int(fn.call(rt, i).getNumber());
      return Value(s);
    });
    install(f, "makeClosure", 1, [](Runtime& rt, const Value&, const Value* a, size_t) {
      int k = int(a[0].getNumber());
      return Function::createFromHostFunction(rt, PropNameID::forAscii(rt, "c"), 1, [k](Runtime&, const Value&, const Value* b, size_t) {
        return Value(int(b[0].getNumber()) + k);
      });
    });

    // 8. holding native objects
    hostGet = std::make_shared<Function>(Function::createFromHostFunction(rt, PropNameID::forAscii(rt, "get"), 0,
        [](Runtime& rt, const Value& self, const Value*, size_t) {
          return Value(self.getObject(rt).getHostObject<Host>(rt)->value);
        }));
    install(f, "hostNew", 1, [this](Runtime& rt, const Value&, const Value* a, size_t) {
      return Object::createFromHostObject(rt, std::make_shared<Host>(int(a[0].getNumber()), valueName, hostGet));
    });
    install(f, "stateNew", 1, [](Runtime& rt, const Value&, const Value* a, size_t) {
      Object o(rt);
      o.setNativeState(rt, std::make_shared<Counter>(int(a[0].getNumber())));
      return o;
    });
    install(f, "stateGet", 1, [](Runtime& rt, const Value&, const Value* a, size_t) {
      return Value(a[0].getObject(rt).getNativeState<Counter>(rt)->value);
    });
    // The same, as a method on a prototype the JS side installs: this-based.
    install(f, "stateGetThis", 0, [](Runtime& rt, const Value& self, const Value*, size_t) {
      return Value(self.getObject(rt).getNativeState<Counter>(rt)->value);
    });
    install(f, "handleNew", 1, [](Runtime&, const Value&, const Value* a, size_t) {
      int h;
      if (!freeSlots.empty()) h = freeSlots.back(), freeSlots.pop_back();
      else h = int(slots.size()), slots.push_back(0);
      slots[h] = int(a[0].getNumber());
      return Value(h);
    });
    install(f, "handleGet", 1, [](Runtime&, const Value&, const Value* a, size_t) { return Value(slots[size_t(a[0].getNumber())]); });
    install(f, "handleFree", 1, [](Runtime&, const Value&, const Value* a, size_t) {
      freeSlots.push_back(int(a[0].getNumber()));
      return Value::undefined();
    });
    global.setProperty(rt, "F", std::move(f));
  }

  int run(const char* path) {
    std::ifstream file(path, std::ios::binary);
    std::string bytes((std::istreambuf_iterator<char>(file)), std::istreambuf_iterator<char>());
    try {
      runtime->evaluateJavaScript(std::make_shared<StringBuffer>(std::move(bytes)), path);
      auto limit = std::chrono::steady_clock::now() + std::chrono::seconds(600);
      while (!done) {
        runtime->drainMicrotasks();
        if (done) break;
        if (std::chrono::steady_clock::now() > limit) throw std::runtime_error("JS timeout");
        loop.runOne(true);
      }
    } catch (const JSError& e) {
      std::cerr << e.what() << std::endl;
      return 1;
    }
    return failed ? 1 : 0;
  }
};
}  // namespace

int main(int argc, char** argv) {
  if (argc < 2) {
    std::cerr << "usage: floors <bytecode.hbc>" << std::endl;
    return 2;
  }
  auto* floors = new Floors;  // leaked: the worker thread outlives main's scope
  int status = floors->run(argv[1]);
  std::cout.flush();
  std::_Exit(status);
}
