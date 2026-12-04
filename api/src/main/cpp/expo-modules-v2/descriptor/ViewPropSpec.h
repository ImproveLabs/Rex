#pragma once

#include <string>

#include <expo-modules-v2/descriptor/ExpectedType.h>

namespace expo::modules::v2::descriptor {
  struct ViewPropSpec {
    std::string name;
    ExpectedType type;
  };
} // namespace expo::modules::v2::descriptor
