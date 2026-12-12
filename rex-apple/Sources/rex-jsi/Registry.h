#pragma once
#include <string>
#include <vector>

#include "rex_js.h"

namespace rex::js {
inline std::string text(RexJsSpan s) { return {reinterpret_cast<const char*>(s.data), s.len}; }
const RexJsModule* find(const std::string& name);
std::vector<std::string> names();
}  // namespace rex::js
