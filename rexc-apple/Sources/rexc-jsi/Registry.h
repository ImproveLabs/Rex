#pragma once
#include <string>
#include <vector>

#include "rexc_js.h"

namespace rexc::js {
inline std::string text(RexcJsSpan s) { return {reinterpret_cast<const char*>(s.data), s.len}; }
const RexcJsModule* find(const std::string& name);
std::vector<std::string> names();
}  // namespace rexc::js
