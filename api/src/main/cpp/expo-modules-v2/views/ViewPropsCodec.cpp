#include <expo-modules-v2/views/ViewPropsCodec.h>

#include <array>
#include <atomic>
#include <bit>
#include <cstring>
#include <exception>
#include <optional>

#include <kolibri/LocalFrame.h>
#include <kolibri/binary/BinaryBuffer.h>
#include <kolibri/env.h>
#include <kolibri/utils.h>

#include <expo-modules-v2/converter/encoders/BufferEncode.h>
#include <expo-modules-v2/converter/encoders/EncodeCommon.h>
#include <expo-modules-v2/converter/encoders/JniEncode.h>
#include <expo-modules-v2/jni/JViewPropsInput.h>
#include <expo-modules-v2/utils/Log.h>
#include <expo-modules-v2/utils/Throw.h>
#include <expo-modules-v2/views/StagedViewProps.h>

namespace expo::modules::v2::views {
  namespace {
    /** Numbers the codecs, for the runtime data keys of their names. */
    std::atomic<uint64_t> nextCodecNumber{1};

    /** Prop names up to this long are looked up in place; longer ones go through `utf8`. */
    constexpr size_t kMaxInPlaceName = 64;

    using Wire = ViewPropsCodec::Wire;

    void setBit(PropMask& mask, const size_t index) {
      mask[index / 64] |= uint64_t{1} << (index % 64);
    }

    bool getBit(const PropMask& mask, const size_t index) {
      return (mask[index / 64] >> (index % 64)) & 1;
    }

    /** How a prop of [type] crosses: a scalar raw, nullable or not; a type that uses the buffer buffered. */
    Wire wireOf(const ExpectedType& type) {
      if (type.usesBuffer()) {
        return Wire::BUFFERED;
      }
      // Nullable scalars too: `stage` sends null and undefined as a reset, so a value that crosses is
      // never null and needs no box.
      switch (type.kind()) {
        case CppType::BOOLEAN: return Wire::BOOLEAN;
        case CppType::INT: return Wire::INT;
        case CppType::LONG: return Wire::LONG;
        case CppType::FLOAT: return Wire::FLOAT;
        case CppType::DOUBLE: return Wire::DOUBLE;
        default: return Wire::OBJECT;
      }
    }

    void logNotApplied(const std::string& name, const char* reason) {
      logLine("View prop '" + name + "' was not applied: " + reason);
    }
  } // namespace

  ViewPropsCodec::ViewPropsCodec(JNIEnv* env, jobject decoder)
    : props_(kolibri::UnownedRef<JViewPropsDecoder>(decoder)->encodeSpec(env)),
      decoder_(kolibri::GlobalRef<JViewPropsDecoder>::make(env, decoder)),
      // UUID will always look like that: 6578706f-7632-1000-8000-N, where N is the next codec number
      runtimeDataId_(
        0x6578706f /* expo */,
        0x7632 /* v2 */,
        0x1000,
        0x8000,
        nextCodecNumber.fetch_add(1)
      ) {
    indexes_.reserve(props_.size());
    wires_.reserve(props_.size());
    words_ = (props_.size() + 63) / 64;
    for (size_t i = 0; i < props_.size(); i++) {
      indexes_.emplace(props_[i].name, i);
      wires_.push_back(wireOf(props_[i].type));
    }

    const jclass decoderClass = env->GetObjectClass(decoder);
    decode_ = env->GetMethodID(decoderClass, kDecodeMethod, kDecodeSignature);
    if (decode_ == nullptr) {
      env->ExceptionClear();
      const std::string className = kolibri::describeClass(env, decoderClass);
      env->DeleteLocalRef(decoderClass);
      throwInvalidArgument({
        className,
        " must declare `",
        kDecodeMethod,
        kDecodeSignature,
        "`: baseHandle, payloadLength, releasedCount and mode",
      });
    }
    env->DeleteLocalRef(decoderClass);
  }

  std::optional<size_t> ViewPropsCodec::indexOf(std::string_view name) const {
    const auto entry = indexes_.find(name);
    if (entry == indexes_.end()) {
      return std::nullopt;
    }
    return entry->second;
  }

  std::shared_ptr<const ViewPropsCodec::RuntimeNames> ViewPropsCodec::namesIn(facebook::jsi::Runtime& rt) const {
    if (const auto data = rt.getRuntimeData(runtimeDataId_)) {
      return std::static_pointer_cast<const RuntimeNames>(data);
    }

    auto names = std::make_shared<RuntimeNames>();
    names->ids.reserve(props_.size());
    for (const auto& prop: props_) {
      names->ids.push_back(facebook::jsi::PropNameID::forUtf8(rt, prop.name));
    }
    rt.setRuntimeData(runtimeDataId_, names);
    return names;
  }

  std::optional<size_t> ViewPropsCodec::indexOf(facebook::jsi::Runtime& rt, const facebook::jsi::String& name) const {
    char chars[kMaxInPlaceName];
    size_t length = 0;
    bool inPlace = true;
    // Hermes can hand an ASCII string over as UTF-16 units, so those are narrowed when they are ASCII.
    auto sink = [&](const bool ascii, const void* data, const size_t count) {
      if (!inPlace) {
        return;
      }
      if (length + count > kMaxInPlaceName) {
        inPlace = false;
        return;
      }
      if (ascii) {
        std::memcpy(chars + length, data, count);
      } else {
        const auto* units = static_cast<const char16_t*>(data);
        for (size_t i = 0; i < count; i++) {
          if (units[i] >= 0x80) {
            inPlace = false;
            return;
          }
          chars[length + i] = static_cast<char>(units[i]);
        }
      }
      length += count;
    };
    name.getStringData(rt, sink);
    if (!inPlace) {
      return indexOf(name.utf8(rt));
    }
    return indexOf(std::string_view(chars, length));
  }

  ViewPropsCodec::StageResult ViewPropsCodec::stage(
    facebook::jsi::Runtime& rt,
    const facebook::jsi::Object& props,
    const int64_t baseHandle
  ) const {
    const facebook::jsi::Array names = props.getPropertyNames(rt);
    const size_t nameCount = names.size(rt);

    StageResult result;
    result.onlyOwnProps = true;
    bool anyPresent = false;
    for (size_t i = 0; i < nameCount; i++) {
      const facebook::jsi::String name = names.getValueAtIndex(rt, i).getString(rt);
      if (const auto index = indexOf(rt, name)) {
        setBit(result.ownProps, *index);
        anyPresent = true;
      } else {
        result.onlyOwnProps = false;
      }
    }
    if (!anyPresent) {
      return result;
    }
    result.handle = stagePresent(rt, props, result.ownProps, baseHandle);
    return result;
  }

  int64_t ViewPropsCodec::stagePresent(
    facebook::jsi::Runtime& rt,
    const facebook::jsi::Object& props,
    const PropMask& present,
    const int64_t baseHandle
  ) const {
    // By the cached property names: a property read by a `jsi::String` looks the name up first.
    const std::shared_ptr<const RuntimeNames> ids = namesIn(rt);
    JNIEnv* env = kolibri::getEnv();

    // The committing thread's bridge buffer holds the payload until `decode` has read it. When the
    // buffer is in use, the props take the slow mode and no handle is released.
    const kolibri::binary::BinaryBuffer::Claim claim;
    kolibri::binary::BinaryBuffer* out = claim ? &claim.buffer() : nullptr;
    size_t released = 0;
    if (out != nullptr) {
      out->clear();
      // First, so that the props can't push them out of the buffer.
      released = StagedViewProps::drainReleased(*out, kMaxReleasedPerStage);
    }
    const size_t releasedEnd = out != nullptr ? out->size() : 0;

    PropMask setProps{};
    PropMask resetProps{};
    PropMask failedProps{};
    std::optional<kolibri::Ref<kolibri::JObjectArray>> objects;
    jsize objectCount = 0;
    auto pushObject = [&](jobject element) {
      if (!objects) {
        objects.emplace(JViewPropsInput::prepareObjects(env));
      }
      (*objects)->setElement(env, objectCount++, element);
      env->DeleteLocalRef(element);
    };

    // One pass over the props the commit sets, in index order. [slow] puts every value in the object
    // array; otherwise values go in the buffer by their wire kind. A prop that fails is logged once.
    auto encodeAll = [&](const bool slow) {
      for (size_t w = 0; w < words_; w++) {
        for (uint64_t pending = present[w]; pending != 0; pending &= pending - 1) {
          const size_t index = w * 64 + static_cast<size_t>(std::countr_zero(pending));
          if (getBit(failedProps, index)) {
            continue;
          }
          const descriptor::ViewPropSpec& prop = props_[index];
          // As on iOS: a value that doesn't convert changes no prop. A later update can still set it.
          try {
            const facebook::jsi::Value value = props.getProperty(rt, ids->ids[index]);
            if (value.isNull() || value.isUndefined()) {
              setBit(resetProps, index);
              continue;
            }
            if (slow) {
              pushObject(encodeToJni(env, rt, value, prop.type));
            } else {
              switch (wires_[index]) {
                case Wire::BOOLEAN:
                  out->write<uint8_t>(boolOf(value) ? 1 : 0);
                  break;
                case Wire::INT:
                  out->write<int32_t>(static_cast<int32_t>(numberOf(value)));
                  break;
                case Wire::LONG:
                  out->write<int64_t>(static_cast<int64_t>(numberOf(value)));
                  break;
                case Wire::FLOAT:
                  out->write<float>(static_cast<float>(numberOf(value)));
                  break;
                case Wire::DOUBLE:
                  out->write<double>(numberOf(value));
                  break;
                case Wire::BUFFERED: {
                  const size_t start = out->size();
                  try {
                    out->write<int32_t>(0);
                    encodeToBuffer(rt, value, prop.type, *out);
                  } catch (const kolibri::binary::BufferOverflow&) {
                    throw;
                  } catch (...) {
                    out->setSize(start);
                    throw;
                  }
                  out->writeAt<int32_t>(start, static_cast<int32_t>(out->size() - start - sizeof(int32_t)));
                  break;
                }
                case Wire::OBJECT:
                  pushObject(encodeToJni(env, rt, value, prop.type));
                  break;
              }
            }
            setBit(setProps, index);
          } catch (const kolibri::binary::BufferOverflow&) {
            throw;
          } catch (const std::exception& error) {
            setBit(failedProps, index);
            logNotApplied(prop.name, error.what());
          }
        }
      }
    };

    bool slow = out == nullptr;
    if (!slow) {
      try {
        // The masks go first; they are written once the values have settled them.
        for (size_t w = 0; w < 2 * words_; w++) {
          out->write<uint64_t>(0);
        }
        encodeAll(false);
        for (size_t w = 0; w < words_; w++) {
          out->writeAt<uint64_t>(releasedEnd + w * 8, setProps[w]);
          out->writeAt<uint64_t>(releasedEnd + (words_ + w) * 8, resetProps[w]);
        }
      } catch (const kolibri::binary::BufferOverflow&) {
        // Start over in the slow mode, every value in the object array.
        slow = true;
        out->setSize(releasedEnd);
        setProps = {};
        resetProps = {};
        objectCount = 0;
      }
    }
    if (slow) {
      // The masks are the first element; they are filled in once the values are encoded.
      pushObject(env->NewLongArray(static_cast<jsize>(2 * words_)));
      encodeAll(true);
    }

    bool anyChange = released != 0;
    for (size_t w = 0; w < words_; w++) {
      anyChange |= (setProps[w] | resetProps[w]) != 0;
    }
    if (!anyChange) {
      return 0;
    }
    if (slow) {
      const auto masks = static_cast<jlongArray>((*objects)->getElement(env, 0).release());
      env->SetLongArrayRegion(masks, 0, static_cast<jsize>(words_), reinterpret_cast<const jlong*>(setProps.data()));
      env->SetLongArrayRegion(
        masks,
        static_cast<jsize>(words_),
        static_cast<jsize>(words_),
        reinterpret_cast<const jlong*>(resetProps.data())
      );
      env->DeleteLocalRef(masks);
    }

    const jint payloadLength = static_cast<jint>(out != nullptr ? out->size() : 0);
    const jint mode = (objectCount << 1) | (slow ? kSlowMode : 0);
    // No check for a pending exception: `ViewPropsDecoder.stage` catches every throwable and returns
    // 0, which keeps the base props. Only an error thrown while it handles another, as when it runs
    // out of memory, can still leave the call, and the app does not recover from that.
    const jlong handle = env->CallLongMethod(
      decoder_.get(),
      decode_,
      static_cast<jlong>(baseHandle),
      payloadLength,
      static_cast<jint>(released),
      mode
    );
    return static_cast<int64_t>(handle);
  }
} // namespace expo::modules::v2::views
