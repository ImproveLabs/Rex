#include <hermes/hermes.h>
#include <rex-jsi/Modules.h>
#include <rex-jsi/Registry.h>

#include <chrono>
#include <fstream>
#include <iostream>
#include <iterator>

extern "C" bool register_fixture();
using namespace facebook::jsi;
#ifdef REX_CHECK_ALLOCATIONS
void checkAllocations(Runtime&, const Object&);
#endif

namespace {
struct Instance {
  std::unique_ptr<facebook::hermes::HermesRuntime> runtime = facebook::hermes::makeHermesRuntime();
  rex::js::Modules bridge;

  Instance() {
    auto& rt = *runtime;
    Object expo(rt), modules(rt);
    for (const auto& name : rex::js::names()) {
      modules.setProperty(rt, name.c_str(), std::move(bridge.get(rt, name).value()));
    }
#ifdef REX_CHECK_ALLOCATIONS
    checkAllocations(rt, modules);
#endif
    expo.setProperty(rt, "modules", std::move(modules));
    rt.global().setProperty(rt, "expo", std::move(expo));
    auto start = std::chrono::steady_clock::now();
    rt.global().setProperty(
        rt, "now",
        Function::createFromHostFunction(
            rt, PropNameID::forAscii(rt, "now"), 0, [start](Runtime&, const Value&, const Value*, size_t) {
              return Value(
                  std::chrono::duration<double, std::nano>(std::chrono::steady_clock::now() - start).count());
            }));
    rt.global().setProperty(
        rt, "log",
        Function::createFromHostFunction(rt, PropNameID::forAscii(rt, "log"), 1,
                                         [](Runtime& rt, const Value&, const Value* args, size_t count) {
                                           if (count) std::cout << args[0].toString(rt).utf8(rt) << std::endl;
                                           return Value::undefined();
                                         }));
  }

  void run(const std::shared_ptr<StringBuffer>& code, const char* path) {
    try {
      runtime->evaluateJavaScript(code, path);
    } catch (const JSError& error) {
      // Keep engine-owned exception handles inside the runtime's lifetime.
      throw std::runtime_error(error.what());
    }
  }
};
}  // namespace

int main(int argc, char** argv) try {
  if (argc < 2) throw std::runtime_error("usage: runner file.hbc [--reload]");
  if (!register_fixture()) throw std::runtime_error("registration failed");
  std::ifstream file(argv[1], std::ios::binary);
  std::string bytes{std::istreambuf_iterator<char>(file), {}};
  if (bytes.compare(0, 8, "\xc6\x1f\xbc\x03\xc1\x03\x19\x1f", 8) != 0)
    throw std::runtime_error("expected Hermes bytecode");
  auto code = std::make_shared<StringBuffer>(std::move(bytes));
  Instance first;
  first.run(code, argv[1]);
  if (argc > 2 && std::string(argv[2]) == "--reload") {
    {
      Instance second;
      second.run(code, argv[1]);
      first.run(code, argv[1]);
    }
    Instance reopened;
    reopened.run(code, argv[1]);
    first.run(code, argv[1]);
  }
  return 0;
} catch (const std::exception& e) {
  std::cerr << e.what() << '\n';
  return 1;
}
