#include "hermes_harness.h"

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <fstream>
#include <functional>
#include <hermes/hermes.h>
#include <jsi/jsi.h>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <unordered_map>
#include <vector>

namespace {

using namespace facebook::jsi;

char* dupCStr(const char* text) {
  if (!text) {
    return nullptr;
  }
  const size_t len = std::strlen(text);
  char* out = static_cast<char*>(std::malloc(len + 1));
  if (out) {
    std::memcpy(out, text, len + 1);
  }
  return out;
}

class FileBuffer final : public Buffer {
public:
  explicit FileBuffer(std::string bytes) : bytes_(std::move(bytes)) {}
  size_t size() const override { return bytes_.size(); }
  const uint8_t* data() const override { return reinterpret_cast<const uint8_t*>(bytes_.data()); }

private:
  std::string bytes_;
};

std::mutex gReportMutex;
std::unordered_map<Runtime*, std::vector<std::string>> gReportedByRuntime;

}  // namespace

struct RexTestHermesSession {
  void* callbackContext = nullptr;
  RexTestGetModuleFn getModule = nullptr;
  RexTestGetNamesFn getNames = nullptr;
  RexTestFreeNamesFn freeNames = nullptr;

  std::mutex queueMutex;
  std::condition_variable queueCv;
  bool stopping = false;
  std::deque<std::function<void()>> queue;
  std::thread jsThread;
  std::thread::id jsThreadId;

  std::unique_ptr<facebook::hermes::HermesRuntime> rt;
  std::atomic<size_t> postCount{0};
  std::vector<std::string> reportedErrors;
};

namespace {

class ExpoModulesHostObject final : public HostObject {
public:
  explicit ExpoModulesHostObject(RexTestHermesSession* session) : session_(session) {}

  Value get(Runtime& rt, const PropNameID& prop) override {
    const std::string name = prop.utf8(rt);
    Object out(rt);
    char* err = nullptr;
    const bool found = session_->getModule(session_->callbackContext, &rt, name.c_str(), &out, &err);
    if (err != nullptr) {
      std::string message(err);
      std::free(err);
      if (message == "__SWIFT_ONLY_MODULE__") {
        Object swiftObj(rt);
        swiftObj.setProperty(
            rt,
            "ping",
            Function::createFromHostFunction(
                rt,
                PropNameID::forAscii(rt, "ping"),
                0,
                [](Runtime& rtRef, const Value&, const Value*, size_t) {
                  return String::createFromAscii(rtRef, "swift");
                }));
        return Value(rt, swiftObj);
      }
      throw JSError(rt, message);
    }
    if (!found) {
      return Value::undefined();
    }
    return Value(rt, out);
  }

  void set(Runtime& rt, const PropNameID& prop, const Value&) override {
    throw JSError(rt, "Cannot assign to expo.modules." + prop.utf8(rt));
  }

  std::vector<PropNameID> getPropertyNames(Runtime& rt) override {
    const char** rawNames = nullptr;
    const size_t count = session_->getNames(session_->callbackContext, &rawNames);
    std::vector<PropNameID> props;
    props.reserve(count);
    for (size_t i = 0; i < count; ++i) {
      props.push_back(PropNameID::forUtf8(rt, rawNames[i]));
    }
    session_->freeNames(rawNames, count);
    return props;
  }

private:
  RexTestHermesSession* session_;
};

void enqueueOnJsThread(RexTestHermesSession* session, std::function<void()> fn) {
  {
    std::lock_guard lock(session->queueMutex);
    if (session->stopping) {
      return;
    }
    session->queue.push_back(std::move(fn));
  }
  session->queueCv.notify_one();
}

void drainSyncOnJsThread(RexTestHermesSession* session, std::function<void()> fn) {
  std::mutex doneMutex;
  std::condition_variable doneCv;
  bool done = false;
  enqueueOnJsThread(session, [&]() {
    fn();
    {
      std::lock_guard lock(doneMutex);
      done = true;
    }
    doneCv.notify_one();
  });
  std::unique_lock lock(doneMutex);
  doneCv.wait(lock, [&]() { return done; });
}

}  // namespace

RexTestHermesSession* rex_hermes_start(
    void* callbackContext,
    RexTestGetModuleFn getModule,
    RexTestGetNamesFn getNames,
    RexTestFreeNamesFn freeNames) {
  auto* session = new RexTestHermesSession();
  session->callbackContext = callbackContext;
  session->getModule = getModule;
  session->getNames = getNames;
  session->freeNames = freeNames;

  std::mutex readyMutex;
  std::condition_variable readyCv;
  bool ready = false;

  session->jsThread = std::thread([session, &readyMutex, &readyCv, &ready]() {
    session->jsThreadId = std::this_thread::get_id();
    session->rt = facebook::hermes::makeHermesRuntime(
        ::hermes::vm::RuntimeConfig::Builder().withMicrotaskQueue(true).build());
    {
      std::lock_guard lock(readyMutex);
      ready = true;
    }
    readyCv.notify_one();

    for (;;) {
      std::function<void()> task;
      {
        std::unique_lock lock(session->queueMutex);
        session->queueCv.wait(lock, [&]() { return !session->queue.empty() || session->stopping; });
        if (session->queue.empty() && session->stopping) {
          break;
        }
        task = std::move(session->queue.front());
        session->queue.pop_front();
      }
      if (task) {
        task();
        if (session->rt) {
          session->rt->drainMicrotasks();
        }
      }
    }

    // Install nothing more; release runtime on its JS thread once pre-destroy cleanup has run.
    {
      std::lock_guard lock(gReportMutex);
      if (auto it = gReportedByRuntime.find(session->rt.get()); it != gReportedByRuntime.end()) {
        session->reportedErrors = std::move(it->second);
        gReportedByRuntime.erase(it);
      }
    }
    session->rt.reset();
  });

  {
    std::unique_lock lock(readyMutex);
    readyCv.wait(lock, [&]() { return ready; });
  }

  drainSyncOnJsThread(session, [session]() {
    auto& rt = *session->rt;
    Object expo(rt);
    auto modules = Object::createFromHostObject(rt, std::make_shared<ExpoModulesHostObject>(session));
    expo.setProperty(rt, "modules", std::move(modules));
    rt.global().setProperty(rt, "expo", std::move(expo));
    rt.global().setProperty(rt, "globalThis", Value(rt, rt.global()));
  });

  return session;
}

void rex_hermes_run_sync(RexTestHermesSession* session, RexTestRtFn fn, void* ctx) {
  drainSyncOnJsThread(session, [session, fn, ctx]() {
    fn(ctx, session->rt.get());
  });
}

void rex_hermes_post_on_js_thread(
    void* sessionPointer,
    RexTestVoidFn run,
    void* taskContext,
    RexTestVoidFn destroy) {
  auto* session = static_cast<RexTestHermesSession*>(sessionPointer);
  if (!session) {
    destroy(taskContext);
    return;
  }
  struct Box {
    RexTestHermesSession* session;
    RexTestVoidFn run;
    void* taskContext;
    RexTestVoidFn destroy;
    bool consumed = false;
    Box(RexTestHermesSession* s, RexTestVoidFn r, void* c, RexTestVoidFn d)
        : session(s), run(r), taskContext(c), destroy(d) {}
    Box(const Box&) = delete;
    Box& operator=(const Box&) = delete;
    ~Box() {
      if (!consumed && destroy) {
        destroy(taskContext);
      }
    }
  };
  auto box = std::make_shared<Box>(session, run, taskContext, destroy);
  {
    std::lock_guard lock(session->queueMutex);
    if (session->stopping) {
      return;
    }
    session->postCount.fetch_add(1, std::memory_order_relaxed);
    session->queue.push_back([box]() {
      if (std::this_thread::get_id() != box->session->jsThreadId) {
        std::abort();
      }
      box->consumed = true;
      box->run(box->taskContext);
    });
  }
  session->queueCv.notify_one();
}

void rex_hermes_report_js_error(void* runtimePointer, const void* jsErrorPointer) {
  auto* rt = static_cast<Runtime*>(runtimePointer);
  const auto* error = static_cast<const JSError*>(jsErrorPointer);
  std::lock_guard lock(gReportMutex);
  gReportedByRuntime[rt].push_back(error->getMessage());
}

bool rex_hermes_eval_hbc(RexTestHermesSession* session, const char* hbcPath, char** outError) {
  if (outError) {
    *outError = nullptr;
  }
  std::ifstream input(hbcPath, std::ios::binary);
  if (!input) {
    if (outError) *outError = dupCStr("Failed to open bytecode file");
    return false;
  }
  std::string bytes((std::istreambuf_iterator<char>(input)), std::istreambuf_iterator<char>());
  bool ok = true;
  std::string message;
  drainSyncOnJsThread(session, [&]() {
    try {
      session->rt->evaluateJavaScript(std::make_shared<FileBuffer>(std::move(bytes)), hbcPath);
    } catch (const JSError& err) {
      ok = false;
      message = err.getMessage();
    } catch (const std::exception& err) {
      ok = false;
      message = err.what();
    }
  });
  if (!ok && outError) {
    *outError = dupCStr(message.c_str());
  }
  return ok;
}

bool rex_hermes_wait_flag(RexTestHermesSession* session, const char* flagName, int timeoutMs) {
  const auto deadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(timeoutMs);
  while (std::chrono::steady_clock::now() < deadline) {
    if (rex_hermes_get_bool_prop(session, flagName)) {
      return true;
    }
    std::this_thread::sleep_for(std::chrono::milliseconds(5));
  }
  return rex_hermes_get_bool_prop(session, flagName);
}

bool rex_hermes_get_bool_prop(RexTestHermesSession* session, const char* propName) {
  bool result = false;
  drainSyncOnJsThread(session, [&]() {
    auto val = session->rt->global().getProperty(*session->rt, propName);
    result = val.isBool() && val.getBool();
  });
  return result;
}

size_t rex_hermes_post_count(RexTestHermesSession* session) {
  return session->postCount.load(std::memory_order_relaxed);
}

size_t rex_hermes_reported_error_count(RexTestHermesSession* session) {
  {
    std::lock_guard lock(gReportMutex);
    if (session->rt) {
      auto it = gReportedByRuntime.find(session->rt.get());
      if (it != gReportedByRuntime.end()) {
        return it->second.size();
      }
    }
  }
  return session->reportedErrors.size();
}

const char* rex_hermes_last_reported_error(RexTestHermesSession* session) {
  std::lock_guard lock(gReportMutex);
  if (session->rt) {
    auto it = gReportedByRuntime.find(session->rt.get());
    if (it != gReportedByRuntime.end() && !it->second.empty()) {
      return it->second.back().c_str();
    }
  }
  if (!session->reportedErrors.empty()) {
    return session->reportedErrors.back().c_str();
  }
  return nullptr;
}

void rex_hermes_stop(RexTestHermesSession* session, RexTestVoidFn beforeDestroy, void* beforeCtx) {
  if (beforeDestroy) {
    drainSyncOnJsThread(session, [beforeDestroy, beforeCtx]() {
      beforeDestroy(beforeCtx);
    });
  }
  {
    std::lock_guard lock(session->queueMutex);
    session->stopping = true;
  }
  session->queueCv.notify_all();
  if (session->jsThread.joinable()) {
    session->jsThread.join();
  }
  delete session;
}

void rex_hermes_free_string(char* str) {
  std::free(str);
}
