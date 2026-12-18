#include "Bytes.h"

namespace rexc::js {
using namespace facebook::jsi;
namespace {
class Storage final : public MutableBuffer {
  RexcJsOwnedBytes bytes_;

 public:
  explicit Storage(RexcJsOwnedBytes bytes) : bytes_(bytes) {}
  ~Storage() override { bytes_.release(bytes_.data, bytes_.len, bytes_.capacity); }
  size_t size() const override { return bytes_.len; }
  uint8_t* data() override { return bytes_.data; }
};
}  // namespace

RexcJsHandle makeBytes(RexcJsCall* c, RexcJsOwnedBytes bytes) {
  std::shared_ptr<Storage> storage;
  try {
    storage = std::make_shared<Storage>(bytes);
  } catch (...) {
    bytes.release(bytes.data, bytes.len, bytes.capacity);
    throw;
  }
  auto& rt = c->rt;
  return c->keep(Uint8Array(rt, ArrayBuffer(rt, std::move(storage)), 0, bytes.len));
}

bool bytes(RexcJsCall* c, RexcJsHandle handle, RexcJsSpan* out) {
  auto& rt = c->rt;
  if (!value(handle).isObject()) return false;
  auto obj = value(handle).getObject(rt);
  if (!obj.isUint8Array(rt)) return false;
  auto view = obj.getUint8Array(rt);
  auto array = view.buffer(rt);
  size_t offset = view.byteOffset(rt), len = view.byteLength(rt);
  if (offset > array.size(rt) || len > array.size(rt) - offset) return false;
  *out = {len ? array.data(rt) + offset : nullptr, len};
  return true;
}
}  // namespace rexc::js
