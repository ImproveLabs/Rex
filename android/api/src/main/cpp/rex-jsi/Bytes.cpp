#include "Bytes.h"

#include <cmath>

namespace rex::js {
using namespace facebook::jsi;
namespace {
class Storage final : public MutableBuffer {
  RexJsOwnedBytes bytes_;

 public:
  explicit Storage(RexJsOwnedBytes bytes) : bytes_(bytes) {}
  ~Storage() override { bytes_.release(bytes_.data, bytes_.len, bytes_.capacity); }
  size_t size() const override { return bytes_.len; }
  uint8_t* data() override { return bytes_.data; }
};
}  // namespace

RexJsHandle makeBytes(RexJsCall* c, RexJsOwnedBytes bytes) {
  std::shared_ptr<Storage> storage;
  try {
    storage = std::make_shared<Storage>(bytes);
  } catch (...) {
    bytes.release(bytes.data, bytes.len, bytes.capacity);
    throw;
  }
  auto& rt = c->rt;
  return c->keep(rt.global()
                     .getPropertyAsFunction(rt, "Uint8Array")
                     .callAsConstructor(rt, ArrayBuffer(rt, std::move(storage))));
}

bool bytes(RexJsCall* c, RexJsHandle handle, RexJsSpan* out) {
  auto& rt = c->rt;
  if (!value(handle).isObject()) return false;
  auto view = value(handle).getObject(rt);
  if (!view.instanceOf(rt, rt.global().getPropertyAsFunction(rt, "Uint8Array"))) return false;
  auto buffer = view.getProperty(rt, "buffer");
  auto start = view.getProperty(rt, "byteOffset");
  auto length = view.getProperty(rt, "byteLength");
  if (!buffer.isObject() || !buffer.getObject(rt).isArrayBuffer(rt) || !start.isNumber() ||
      !length.isNumber())
    return false;
  auto array = buffer.getObject(rt).getArrayBuffer(rt);
  double offset = start.getNumber(), len = length.getNumber();
  if (!(offset >= 0 && offset <= array.size(rt) && len >= 0 && len <= array.size(rt) - offset &&
        offset == std::trunc(offset) && len == std::trunc(len)))
    return false;
  *out = {len ? array.data(rt) + static_cast<size_t>(offset) : nullptr, static_cast<size_t>(len)};
  return true;
}
}  // namespace rex::js
