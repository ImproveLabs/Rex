#pragma once
#include "Call.h"
namespace rex::js {
bool bytes(RexJsCall*, RexJsHandle, RexJsSpan*);
RexJsHandle makeBytes(RexJsCall*, RexJsOwnedBytes);
}  // namespace rex::js
