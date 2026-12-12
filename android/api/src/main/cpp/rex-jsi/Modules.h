#pragma once
#include <optional>

#include "Keys.h"

namespace rex::js {
// One per runtime. The owning host caches the returned modules alongside its other modules.
class Modules {
 public:
  std::optional<facebook::jsi::Object> get(facebook::jsi::Runtime&, const std::string&);

 private:
  std::shared_ptr<Keys> keys_;
};
}  // namespace rex::js
