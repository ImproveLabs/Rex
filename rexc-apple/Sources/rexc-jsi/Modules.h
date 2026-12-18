#pragma once
#include <optional>

#include "Host.h"

namespace rexc::js {
struct Scope;
// One per runtime. The owning host caches the returned modules alongside its
// other modules.
class Modules {
 public:
  void attach(facebook::jsi::Runtime&, Host);
  void close(facebook::jsi::Runtime&);
  std::optional<facebook::jsi::Object> get(facebook::jsi::Runtime&, const std::string&);

 private:
  friend struct Inspect;
  std::shared_ptr<Scope> scope_;
};
}  // namespace rexc::js
