#include <expo-modules-v2/jni/JViewPropsDecoder.h>

#include <kolibri/binary/BinaryBuffer.h>
#include <kolibri/binary/BinaryReader.h>

#include <expo-modules-v2/decoders/ViewPropDecoder.h>
#include <expo-modules-v2/utils/Throw.h>

namespace expo::modules::v2 {
  std::vector<descriptor::ViewPropSpec> JViewPropsDecoder::Accessors::encodeSpec(JNIEnv* env) const {
    const auto payloadSize = static_cast<size_t>(callToken(env, Owner::encodeSpec));

    const kolibri::binary::BinaryBuffer::Claim claim;
    if (!claim) {
      throwRuntimeError({"The binary bridge buffer is already in use"});
    }

    kolibri::binary::Reader reader = claim.reader(payloadSize);

    std::vector<descriptor::ViewPropSpec> props = decoders::decodeViewPropSpecs(reader);
    if (!reader.isOnEnd()) {
      throwInvalidArgument({"Trailing bytes in the view props payload"});
    }

    return props;
  }
} // namespace expo::modules::v2
