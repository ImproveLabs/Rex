#pragma once

#include <memory>

#include <react/renderer/components/view/ConcreteViewShadowNode.h>
#include <react/renderer/componentregistry/ComponentDescriptorProvider.h>
#include <react/renderer/core/ConcreteComponentDescriptor.h>

#include <expo-modules-v2/views/StagedViewProps.h>
#include <expo-modules-v2/views/ViewPropsCodec.h>

#include "ExpoViewFlavor.h"

namespace expo::modules::v2::react::views {
  /**
   * The key of the raw props Java gets that carries the handle of the view's staged props. Must stay
   * in sync with `ExpoViewManager.PROPS_HANDLE_KEY`.
   */
  inline constexpr const char* kPropsHandleKey = "__expoViewProps";

  class ExpoViewProps final : public facebook::react::ViewProps {
  public:
    ExpoViewProps() = default;

    /** For a commit that sets none of the base view props: they, and the staged props, stay the same. */
    ExpoViewProps(const ExpoViewProps& other) = default;

    ExpoViewProps(
      const facebook::react::PropsParserContext& context,
      const ExpoViewProps& sourceProps,
      const facebook::react::RawProps& rawProps
    ) : facebook::react::ViewProps(
          context,
          sourceProps,
          rawProps
        ),
        staged(sourceProps.staged) {
    }

    /**
     * The view's own props, staged in Kotlin by the commit that last changed them. Null until a prop
     * of the view is set: the view then has the decoder's defaults.
     */
    v2::views::StagedViewProps::Shared staged;
  };

  extern const char ExpoViewComponentName[];

  using ExpoViewShadowNode = facebook::react::ConcreteViewShadowNode<ExpoViewComponentName, ExpoViewProps>;

  class ExpoViewComponentDescriptor final
    : public facebook::react::ConcreteComponentDescriptor<ExpoViewShadowNode> {
  public:
    explicit ExpoViewComponentDescriptor(const facebook::react::ComponentDescriptorParameters& parameters);

    static facebook::react::ComponentDescriptorProvider provider(std::shared_ptr<const ExpoViewFlavor> flavor);

    facebook::react::ComponentHandle getComponentHandle() const override;

    facebook::react::ComponentName getComponentName() const override;

    facebook::react::Props::Shared cloneProps(
      const facebook::react::PropsParserContext& context,
      const facebook::react::Props::Shared& props,
      facebook::react::RawProps rawProps
    ) const override;

  private:
    const ExpoViewFlavor& flavor() const;

    /**
     * Stages the view's own props that [rawProps] sets, on top of those of [sourceProps]. Returns an
     * empty result, which keeps the props of [sourceProps], when [rawProps] has no JSI object (props
     * from `folly::dynamic`) or staging fails.
     */
    v2::views::ViewPropsCodec::StageResult stageOwnProps(
      const ExpoViewProps& sourceProps,
      const facebook::react::RawProps& rawProps
    ) const;

    /** Whether [ownProps] has an own prop whose name is also a base view prop. */
    bool setsBasePropName(const v2::views::PropMask& ownProps) const;

    /**
     * The view's own props whose names the base view props also have. A commit that sets one of them
     * must parse the base view props too.
     */
    v2::views::PropMask ownPropsThatAreBaseProps_{};
  };
} // namespace expo::modules::v2::react::views
