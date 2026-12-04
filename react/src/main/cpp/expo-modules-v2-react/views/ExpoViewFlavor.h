#pragma once

#include <memory>
#include <string>
#include <utility>

#include <expo-modules-v2/views/ViewPropsCodec.h>

namespace expo::modules::v2::react::views {
  struct ExpoViewFlavor {
    std::string name;
    std::shared_ptr<const v2::views::ViewPropsCodec> codec;

    ExpoViewFlavor(
      std::string name,
      std::shared_ptr<const v2::views::ViewPropsCodec> codec
    ) : name(std::move(name)),
        codec(std::move(codec)) {
    }

    static std::shared_ptr<const ExpoViewFlavor> makeExpoViewFlavor(
      std::string name,
      std::shared_ptr<const v2::views::ViewPropsCodec> codec
    ) {
      return std::make_shared<ExpoViewFlavor>(std::move(name), std::move(codec));
    }
  };
} // namespace expo::modules::v2::react::views
