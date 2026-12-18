#pragma once
#include "Call.h"
namespace rexc::js {
bool bytes(RexcJsCall*, RexcJsHandle, RexcJsSpan*);
RexcJsHandle makeBytes(RexcJsCall*, RexcJsOwnedBytes);
}  // namespace rexc::js
