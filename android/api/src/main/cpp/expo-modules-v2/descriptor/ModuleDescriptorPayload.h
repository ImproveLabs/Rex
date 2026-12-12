#pragma once

#include <string>
#include <vector>

#include <expo-modules-v2/descriptor/EventSpec.h>
#include <expo-modules-v2/descriptor/HostFunctionSpec.h>
#include <expo-modules-v2/descriptor/HostPropertySpec.h>
#include <expo-modules-v2/descriptor/SharedClassSpec.h>
#include <expo-modules-v2/descriptor/ViewSpec.h>

namespace expo::modules::v2::descriptor {
  struct ModuleDescriptorPayload {
    std::vector<HostFunctionSpec> functions;
    std::vector<HostPropertySpec> properties;
    std::vector<SharedClassSpec> sharedClasses;
    std::vector<EventSpec> events;
    std::vector<ViewSpec> views;
    /** Rex: the names of the module's `@RustOnly` events, which JavaScript cannot listen to (modules only). */
    std::vector<std::string> rustOnlyEvents;
  };
} // namespace expo::modules::v2::descriptor
