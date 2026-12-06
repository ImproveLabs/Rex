#include <expo-modules-v2/decoders/ViewDecoder.h>

#include <string>
#include <utility>

namespace expo::modules::v2::decoders {
  std::vector<descriptor::ViewSpec> decodeViewSpecs(kolibri::binary::Reader& reader) {
    const size_t count = reader.readCount();
    std::vector<descriptor::ViewSpec> views;
    views.reserve(count);
    for (size_t i = 0; i < count; i++) {
      std::string propertyName = reader.readString();
      std::string componentName = reader.readString();
      std::string displayName = reader.readString();
      const size_t propCount = reader.readCount();
      std::vector<std::string> propNames;
      propNames.reserve(propCount);
      for (size_t p = 0; p < propCount; p++) {
        propNames.push_back(reader.readString());
      }
      views.push_back(descriptor::ViewSpec{
        .propertyName = std::move(propertyName),
        .componentName = std::move(componentName),
        .displayName = std::move(displayName),
        .propNames = std::move(propNames),
      });
    }
    return views;
  }
} // namespace expo::modules::v2::decoders
