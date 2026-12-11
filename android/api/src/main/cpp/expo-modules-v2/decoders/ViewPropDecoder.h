#pragma once

#include <vector>

#include <kolibri/binary/BinaryReader.h>

#include <expo-modules-v2/descriptor/ViewPropSpec.h>

namespace expo::modules::v2::decoders {
  /** Reads one prop: `name: string, typeCodes: intArray, inline: u8`. */
  [[nodiscard]] descriptor::ViewPropSpec decodeViewPropSpec(kolibri::binary::Reader& reader);

  /** Reads the props of a view: `count: i32, count x prop`, at most `config::kMaxViewProps`. */
  [[nodiscard]] std::vector<descriptor::ViewPropSpec> decodeViewPropSpecs(kolibri::binary::Reader& reader);
} // namespace expo::modules::v2::decoders
