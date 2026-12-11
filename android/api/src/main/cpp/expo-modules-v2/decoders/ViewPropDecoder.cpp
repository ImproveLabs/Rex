#include <expo-modules-v2/decoders/ViewPropDecoder.h>

#include <cstdint>
#include <string>
#include <utility>

#include <expo-modules-v2/Config.h>
#include <expo-modules-v2/decoders/ExpectedTypeDecoder.h>
#include <expo-modules-v2/utils/Throw.h>

namespace expo::modules::v2::decoders {
  descriptor::ViewPropSpec decodeViewPropSpec(kolibri::binary::Reader& reader) {
    std::string name = reader.readString();
    ExpectedType type = decodeExpectedType(reader, /* allowBufferedHead */ true);

    return descriptor::ViewPropSpec{
      .name = std::move(name),
      .type = std::move(type),
    };
  }

  std::vector<descriptor::ViewPropSpec> decodeViewPropSpecs(kolibri::binary::Reader& reader) {
    const size_t count = reader.readCount();
    if (count > config::kMaxViewProps) {
      throwInvalidArgument({
        "A view declares ",
        std::to_string(count),
        " props; at most ",
        std::to_string(config::kMaxViewProps),
        " are supported",
      });
    }

    std::vector<descriptor::ViewPropSpec> props;
    props.reserve(count);
    for (size_t i = 0; i < count; i++) {
      props.push_back(decodeViewPropSpec(reader));
    }
    return props;
  }
} // namespace expo::modules::v2::decoders
