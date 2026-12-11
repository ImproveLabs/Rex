#pragma once

#include <vector>

#include <kolibri/binary/BinaryReader.h>

#include <expo-modules-v2/descriptor/ViewSpec.h>

namespace expo::modules::v2::decoders {
  [[nodiscard]] std::vector<descriptor::ViewSpec> decodeViewSpecs(kolibri::binary::Reader& reader);
} // namespace expo::modules::v2::decoders
