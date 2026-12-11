#include "ExpoViewComponentDescriptor.h"

#include <exception>
#include <stdexcept>
#include <utility>

#include <react/featureflags/ReactNativeFeatureFlags.h>

#include <expo-modules-v2/utils/Log.h>

#include "RawPropsAccess.h"

#ifndef RN_SERIALIZABLE_STATE
#error "RN_SERIALIZABLE_STATE must be defined. The Expo Modules aren't compatible with legacy state."
#endif

namespace expo::modules::v2::react::views {
  const char ExpoViewComponentName[] = "ExpoModulesV2View";

  namespace {
    /** Whether [rawProps] holds the props handle and nothing else, as after a commit that set no base view prop. */
    bool holdsOnlyTheHandle(const folly::dynamic& rawProps) {
      if (!rawProps.isObject() || rawProps.size() != 1) {
        return false;
      }
      const folly::dynamic& key = rawProps.items().begin()->first;
      return key.isString() && key.getString() == kPropsHandleKey;
    }
  } // namespace

  ExpoViewComponentDescriptor::ExpoViewComponentDescriptor(
    const facebook::react::ComponentDescriptorParameters& parameters)
    : ConcreteComponentDescriptor(parameters) {
    if (flavor_ == nullptr || flavor().codec == nullptr) {
      throw std::invalid_argument("ExpoViewComponentDescriptor requires an ExpoViewFlavor with a codec");
    }

    // The parser reads the base view props by name, so it also takes an own prop of the same name,
    // like `accessible` or `width`, into the C++ props that RN lays out and mounts with.
    for (const std::string_view key: rawPropsParserKeys(rawPropsParser_)) {
      if (const auto index = flavor().codec->indexOf(key)) {
        ownPropsThatAreBaseProps_[*index / 64] |= uint64_t{1} << (*index % 64);
      }
    }
  }

  facebook::react::ComponentDescriptorProvider ExpoViewComponentDescriptor::provider(
    std::shared_ptr<const ExpoViewFlavor> flavor) {
    const char* name = flavor->name.c_str();
    return facebook::react::ComponentDescriptorProvider{
      .handle = reinterpret_cast<facebook::react::ComponentHandle>(name),
      .name = name,
      .flavor = std::move(flavor),
      .constructor = &facebook::react::concreteComponentDescriptorConstructor<ExpoViewComponentDescriptor>,
    };
  }

  facebook::react::ComponentHandle ExpoViewComponentDescriptor::getComponentHandle() const {
    return reinterpret_cast<facebook::react::ComponentHandle>(getComponentName());
  }

  facebook::react::ComponentName ExpoViewComponentDescriptor::getComponentName() const {
    return flavor().name.c_str();
  }

  facebook::react::Props::Shared ExpoViewComponentDescriptor::cloneProps(
    const facebook::react::PropsParserContext& context,
    const facebook::react::Props::Shared& props,
    facebook::react::RawProps rawProps
  ) const {
    if (!props && rawProps.isEmpty()) {
      return ExpoViewShadowNode::defaultSharedProps();
    }

    const auto& sourceProps = props
                                ? static_cast<const ExpoViewProps&>(*props)
                                : *ExpoViewShadowNode::defaultSharedProps();

    const v2::views::ViewPropsCodec& codec = *flavor().codec;

    const v2::views::ViewPropsCodec::StageResult staged = stageOwnProps(sourceProps, rawProps);

    // Owned before anything below can throw: the props it is kept for are freed then, and release it.
    v2::views::StagedViewProps::Shared newStaged = staged.handle != 0
                                                     ? v2::views::StagedViewProps::adopt(staged.handle)
                                                     : sourceProps.staged;

    std::shared_ptr<ExpoViewProps> newProps;
    if (props && staged.onlyOwnProps && !setsBasePropName(staged.ownProps)) {
      // The commit sets none of the base view props, so they are those of `sourceProps`: a copy
      // skips the parse, the constructor that converts every base view prop again, and the
      // `folly::dynamic` conversion of the raw props. React sends only the props that changed, so
      // this is the common update of a view whose own props change.
      newProps = std::make_shared<ExpoViewProps>(sourceProps);
      // What the classic path leaves in the raw props for this commit: nothing, or with accumulated
      // raw props, those of `sourceProps` that the copy already has. Raw props that hold only the
      // handle are kept: the handle is written over below.
      if (!facebook::react::ReactNativeFeatureFlags::enableAccumulatedUpdatesInRawPropsAndroid() &&
          !holdsOnlyTheHandle(newProps->rawProps)) {
        newProps->rawProps = folly::dynamic::object();
      }
    } else {
      // The classic path: parses the base view props with the parser that the constructor of
      // `ConcreteComponentDescriptor` prepared.
      rawProps.parse(rawPropsParser_);
      newProps = std::make_shared<ExpoViewProps>(context, sourceProps, rawProps);
      // What Java gets as the view's `ReactStylesDiffMap`: the base view props, and in place of the
      // view's own props the handle of their staged object. The view's props are never turned into
      // `folly::dynamic` and then into a `ReadableNativeMap`.
      newProps->initializeDynamicProps(
        sourceProps,
        rawProps,
        [&codec](const std::string& key
        ) {
          return codec.isOwn(key);
        }
      );
    }
    newProps->staged = std::move(newStaged);

    // In every commit, not only the one that changed them: unless RN accumulates raw props, Java gets
    // the raw props of the last `cloneProps` alone, so a handle written only by a commit that never
    // mounts would never reach Java. A commit that leaves them alone shares them with `sourceProps`
    // and sends the handle the view already has, which the view skips.
    // As a double: `ReadableNativeMap` turns every number into one, `INT64` included. Handles stay
    // below 2^53, so they are exact.
    if (newProps->staged) {
      newProps->rawProps[kPropsHandleKey] = static_cast<double>(newProps->staged->handle());
    }
    return newProps;
  }

  v2::views::ViewPropsCodec::StageResult ExpoViewComponentDescriptor::stageOwnProps(
    const ExpoViewProps& sourceProps,
    const facebook::react::RawProps& rawProps
  ) const {
    const auto jsiProps = jsiRawProps(rawProps);
    if (!jsiProps) {
      return {};
    }

    facebook::jsi::Runtime& rt = jsiProps->runtime;
    const int64_t base = sourceProps.staged ? sourceProps.staged->handle() : 0;

    try {
      return flavor().codec->stage(rt, jsiProps->value.asObject(rt), base);
    } catch (const std::exception& error) {
      logLine(std::string("Props of '") + flavor().name + "' were not staged: " + error.what());
      return {};
    }
  }

  bool ExpoViewComponentDescriptor::setsBasePropName(const v2::views::PropMask& ownProps) const {
    for (size_t w = 0; w < ownPropsThatAreBaseProps_.size(); w++) {
      if ((ownProps[w] & ownPropsThatAreBaseProps_[w]) != 0) {
        return true;
      }
    }
    return false;
  }

  const ExpoViewFlavor& ExpoViewComponentDescriptor::flavor() const {
    return *std::static_pointer_cast<const ExpoViewFlavor>(flavor_);
  }
} // namespace expo::modules::v2::react::views
