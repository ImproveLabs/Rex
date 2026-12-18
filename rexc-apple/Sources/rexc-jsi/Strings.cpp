#include "Strings.h"

namespace rexc::js {
using namespace facebook::jsi;
bool readString(RexcJsCall* c, RexcJsHandle h, RexcJsSpan* out, bool* wide) {
  if (!value(h).isString()) return false;
  auto s = value(h).getString(c->rt);
  auto& storage = c->scratch;
  storage.clear();
  bool ascii = true;
  auto copy = [&](bool narrow, const void* data, size_t count) {
    if (!ascii) return;
    if (narrow) {
      storage.append(static_cast<const char*>(data), count);
      return;
    }
    // Hermes may store plain ASCII in wide strings, e.g. after repeat(). Narrow in
    // one vectorizable pass. Fall back for the whole string if any chunk needs Unicode.
    const auto* units = static_cast<const char16_t*>(data);
    if (count && units[0] >= 128) {
      ascii = false;
      return;
    }
    size_t base = storage.size();
    storage.resize(base + count);
    char16_t bits = 0;
    for (size_t i = 0; i < count; ++i) {
      bits |= units[i];
      storage[base + i] = static_cast<char>(units[i]);
    }
    ascii = bits < 128;
  };
  s.getStringData(c->rt, copy);
  *wide = !ascii;
  if (!ascii) {
    c->wide = s.utf16(c->rt);
    *out = {reinterpret_cast<const uint8_t*>(c->wide.data()), c->wide.size()};
    return true;
  }
  *out = {reinterpret_cast<const uint8_t*>(storage.data()), storage.size()};
  return true;
}

RexcJsHandle makeString(RexcJsCall* c, RexcJsSpan s, bool ascii) {
  return c->keep(ascii ? String::createFromAscii(c->rt, reinterpret_cast<const char*>(s.data), s.len)
                       : String::createFromUtf8(c->rt, s.data, s.len));
}

}  // namespace rexc::js
