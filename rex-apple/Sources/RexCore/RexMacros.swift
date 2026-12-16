// The declarations of the Rex macros. Each has two variants, chosen when RexCore compiles: with
// expo-modules-core, the implementation emits Expo's own expansion (by calling Expo's macro code)
// plus the Rust half; without it, only the Rust half. The variant is the implementation type, so the
// macro code always knows which half to emit, in every role.

#if canImport(ExpoModulesCore)
// A module file imports only RexCore: with Expo, Expo's names (AnyModule, AppContext, JavaScriptValue…) that the
// expansion and `@JS` members use come with it.
@_exported import ExpoModulesCore

/// Binds a Spec: the protocol Rex generates from a module declared in Rust (REX.md, Appendix A). It implements the
/// events (the emit functions and the listener hooks' defaults) and generates, from the requirements, the Rust half
/// (the vtable and one C thunk per member, calling `implementation`), Expo's JavaScript half (Expo's own expansion of
/// the requirements, without the `rs` ones) and, without Expo, the Bun and Node half under `REX_NODE`.
@attached(extension, names: arbitrary)
@attached(peer, names: prefixed(_rexSpec_), prefixed(_rexNode_))
public macro RexSpec(
  name: String,
  implementation: AnyObject.Type,
  fingerprints: [String: String],
  events: [String] = [],
  observed: [String] = [],
  installed: [String] = [],
  rs: [String] = [],
  js: [String] = [],
  rsModule: Bool = false,
  jsModule: Bool = false
) = #externalMacro(module: "RexMacros", type: "RexExpoSpecMacro")

/// The class that implements a Spec: `@RexModule public final class X: XSpec`. It is an Expo module whose JavaScript
/// object binds the Spec's members and then the class's own `@JS` members, registered with Rex so that Rust and every
/// JavaScript runtime share its one instance.
@attached(
  member,
  names: named(_jsName),
  named(_classTypes),
  named(_viewTypes),
  named(appContext),
  named(init),
  named(_decorateModule),
  named(_assertTypesConformance),
  named(_rexEvents),
  named(_rexInstalled),
  named(_rexAttach),
  named(_RexExpoModule),
  named(_rexCreate),
  named(_rexConnect)
)
@attached(memberAttribute)
@attached(extension, conformances: AnyModule, Sendable, RexExpoAttachable, _SharedInstanceModule)
@attached(peer, names: prefixed(_rexVTable_))
public macro RexModule(
  classes: [Any.Type] = [],
  views: [Any.Type] = []
) = #externalMacro(module: "RexMacros", type: "RexExpoModuleMacro")

/// Not a Rex attribute any more: a member Rust calls is declared in Rust, and its Spec's requirement is implemented
/// here. The macro reports that.
@attached(peer)
public macro Rex(_ arguments: Any...) = #externalMacro(module: "RexMacros", type: "RexMemberMacro")

/// `@Record`, plus the binary encoding that Rust reads and writes.
@attached(
  member,
  names: named(_assertTypesConformance),
  named(init),
  named(from),
  named(toDictionary),
  named(toObject),
  named(_PropNames),
  named(decode),
  named(encode),
  named(rexEncode)
)
@attached(extension, conformances: Record, RexEncodable, RexDecodable, Sendable)
public macro RexRecord() = #externalMacro(module: "RexMacros", type: "RexExpoRecordMacro")

/// `@Union`, plus the binary encoding that Rust reads and writes (an Int32 case index, then the case's value).
@attached(
  member,
  names: named(_assertTypesConformance),
  named(decodableKinds),
  named(decode),
  named(encode),
  named(`as`),
  named(_payloadTypeName),
  named(init),
  named(rexEncode)
)
@attached(extension, conformances: JavaScriptDecodable, JavaScriptEncodable, RexEncodable, RexDecodable, Sendable)
public macro RexUnion() = #externalMacro(module: "RexMacros", type: "RexExpoUnionMacro")

#else

/// Binds a Spec: the protocol Rex generates from a module declared in Rust (REX.md, Appendix A). It implements the
/// events (the emit functions and the listener hooks' defaults) and generates, from the requirements, the Rust half
/// (the vtable and one C thunk per member, calling `implementation`), Expo's JavaScript half (Expo's own expansion of
/// the requirements, without the `rs` ones) and, without Expo, the Bun and Node half under `REX_NODE`.
@attached(extension, names: arbitrary)
@attached(peer, names: prefixed(_rexSpec_), prefixed(_rexNode_))
public macro RexSpec(
  name: String,
  implementation: AnyObject.Type,
  fingerprints: [String: String],
  events: [String] = [],
  observed: [String] = [],
  installed: [String] = [],
  rs: [String] = [],
  js: [String] = [],
  rsModule: Bool = false,
  jsModule: Bool = false
) = #externalMacro(module: "RexMacros", type: "RexSpecMacro")

/// The class that implements a Spec: `@RexModule public final class X: XSpec`, registered with Rex.
@attached(member, names: named(init), named(_rexEvents), named(_rexInstalled), named(_rexCreate))
@attached(extension, conformances: Sendable)
@attached(peer, names: prefixed(_rexVTable_))
public macro RexModule() = #externalMacro(module: "RexMacros", type: "RexModuleMacro")

/// Not a Rex attribute any more: a member Rust calls is declared in Rust, and its Spec's requirement is implemented
/// here. The macro reports that.
@attached(peer)
public macro Rex(_ arguments: Any...) = #externalMacro(module: "RexMacros", type: "RexMemberMacro")

@attached(member, names: named(init), named(rexEncode))
// spike/node-host: the implementation adds the Node half's conformance (RexNodeMacros.swift).
@attached(
  extension,
  conformances: RexEncodable, RexDecodable, Sendable, RexNodeRepresentable,
  names: named(init), named(_rexNodeDecode), named(_rexNodeEncode)
)
public macro RexRecord() = #externalMacro(module: "RexMacros", type: "RexNodeRecordMacro")

/// An enum whose cases may carry values, crossing to Rust as an Int32 case index, then the case's values: a tag carries
/// none, `case circle(Double)` its one value, `case segment(from: Point, to: Point)` its labeled values as a record's
/// fields. Bun and Node can't pass one yet (`ERR_REX_NOT_ON_NODE`).
@attached(member, names: named(init), named(rexEncode))
@attached(
  extension,
  conformances: RexEncodable, RexDecodable, Sendable, RexNodeRepresentable,
  names: named(_rexNodeDecode), named(_rexNodeEncode)
)
public macro RexUnion() = #externalMacro(module: "RexMacros", type: "RexUnionMacro")

#endif
