#include "RawPropsAccess.h"

namespace {
  using facebook::react::RawProps;
  using facebook::react::RawPropsParser;

  /**
   * Names one private field: [Tag] is the field's own tag type and [Member] the type of its member
   * pointer. Declares the accessor that [PrivateField] defines; the tag is its argument, so
   * argument-dependent lookup finds it. Each field has its own tag, so two fields of the same type
   * get two accessors.
   */
  template<typename Tag, typename Member>
  struct FieldTag {
    using MemberPointer = Member;
    friend Member memberPointer(Tag);
  };

  /** Defines the accessor of [Tag] to return [member]. */
  template<typename Tag, typename Tag::MemberPointer member>
  struct PrivateField {
    friend typename Tag::MemberPointer memberPointer(Tag) { return member; }
  };

  struct RawPropsMode : FieldTag<RawPropsMode, RawProps::Mode RawProps::*> {};
  struct RawPropsRuntime : FieldTag<RawPropsRuntime, facebook::jsi::Runtime* RawProps::*> {};
  struct RawPropsValue : FieldTag<RawPropsValue, facebook::jsi::Value RawProps::*> {};
  struct RawPropsParserKeys : FieldTag<RawPropsParserKeys, std::vector<std::string_view> RawPropsParser::*> {};

  // Explicit instantiations may name private members.
  template struct PrivateField<RawPropsMode, &RawProps::mode_>;
  template struct PrivateField<RawPropsRuntime, &RawProps::runtime_>;
  template struct PrivateField<RawPropsValue, &RawProps::value_>;
  template struct PrivateField<RawPropsParserKeys, &RawPropsParser::keys_>;

  /** The private field named by [Tag] of [object]. */
  template<typename Tag, typename Owner>
  const auto& field(const Owner& object) {
    return object.*memberPointer(Tag{});
  }
} // namespace

namespace expo::modules::v2::react::views {
  const std::vector<std::string_view>& rawPropsParserKeys(const RawPropsParser& parser) {
    return field<RawPropsParserKeys>(parser);
  }

  std::optional<JSIRawProps> jsiRawProps(const RawProps& rawProps) {
    if (field<RawPropsMode>(rawProps) != RawProps::Mode::JSI) {
      return std::nullopt;
    }

    return JSIRawProps{
      .runtime = *field<RawPropsRuntime>(rawProps),
      .value = field<RawPropsValue>(rawProps),
    };
  }
} // namespace expo::modules::v2::react::views
