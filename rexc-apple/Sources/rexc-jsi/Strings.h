#pragma once
#include "Call.h"
namespace rexc::js {
bool readString(RexcJsCall*, RexcJsHandle, RexcJsSpan*, bool*);
RexcJsHandle makeString(RexcJsCall*, RexcJsSpan, bool);
}  // namespace rexc::js
