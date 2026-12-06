#pragma once

#include <string>
#include <vector>

namespace expo::modules::v2::descriptor {
  struct ViewSpec {
    /** The module object's property: the view's name, or `__expo_default_view__` for the default view. */
    std::string propertyName;
    /** The name React Native knows the view by, e.g. `ViewManagerAdapter_Cards_CardView`. */
    std::string componentName;
    /** The name React DevTools shows, the view's name. */
    std::string displayName;
    std::vector<std::string> propNames;
  };
} // namespace expo::modules::v2::descriptor
