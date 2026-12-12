#pragma once
#include <optional>

#include "Host.h"

namespace rex::js {
struct Scope;
// One per runtime. The owning host caches the returned modules alongside its
// other modules.
class Modules {
public:
  void attach(facebook::jsi::Runtime &, Host);
  void close(facebook::jsi::Runtime &);
  std::optional<facebook::jsi::Object> get(facebook::jsi::Runtime &,
                                           const std::string &);

private:
  std::shared_ptr<Scope> scope_;
};
} // namespace rex::js
