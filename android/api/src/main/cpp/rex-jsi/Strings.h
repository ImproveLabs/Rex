#pragma once
#include "Call.h"
namespace rex::js {
bool readString(RexJsCall*, RexJsHandle, RexJsSpan*, bool*);
RexJsHandle makeString(RexJsCall*, RexJsSpan, bool);
}  // namespace rex::js
