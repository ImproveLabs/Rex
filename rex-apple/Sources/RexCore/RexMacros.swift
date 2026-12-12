// The declarations of the Rex macros. Each has two variants, chosen when RexCore compiles: with
// expo-modules-core, the implementation emits Expo's own expansion (by calling Expo's macro code)
// plus the Rust half; without it, only the Rust half. The variant is the implementation type, so the
// macro code always knows which half to emit, in every role.

#if canImport(ExpoModulesCore)
// A module file imports only RexCore: with Expo, Expo's names (AnyModule, AppContext, JavaScriptValue…) that the
// expansion and `@JS` members use come with it.
@_exported import ExpoModulesCore

/// `@ExpoModule`, plus a vtable that Rust calls. Members marked `@Rex` are bound into the module's
/// JavaScript object exactly as `@JS` members, and into the vtable. Members marked `@JS` stay
/// JavaScript only.
@attached(
  member,
  names: named(_jsName),
  named(_classTypes),
  named(_viewTypes),
  named(appContext),
  named(init),
  named(_decorateModule),
  named(_assertTypesConformance),
  named(_rexName),
  named(_rexVTable),
  named(_rexEvents),
  named(_eventDispatcher),
  named(_rexAttach),
  named(_RexExpoModule),
  named(_rexCreate),
  named(_rexConnect)
)
@attached(memberAttribute)
@attached(extension, conformances: AnyModule, Sendable, RexModule, RexExpoAttachable, _SharedInstanceModule)
@attached(peer, names: prefixed(_rexVTable_))
public macro RexModule(
  _ name: String? = nil,
  classes: [Any.Type] = [],
  views: [Any.Type] = []
) = #externalMacro(module: "RexMacros", type: "RexExpoModuleMacro")

/// `@JS`, plus an entry in the module's Rust vtable.
@attached(peer, names: arbitrary)
public macro Rex(_ jsName: String? = nil, _ options: JSOptions...) =
  #externalMacro(module: "RexMacros", type: "RexExpoMemberMacro")

@attached(peer, names: arbitrary)
public macro Rex(_ options: JSOptions...) =
  #externalMacro(module: "RexMacros", type: "RexExpoMemberMacro")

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
  named(rexEncode),
  named(_rexLayout)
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
  named(rexEncode),
  named(_rexLayout)
)
@attached(extension, conformances: JavaScriptDecodable, JavaScriptEncodable, RexEncodable, RexDecodable, Sendable)
public macro RexUnion() = #externalMacro(module: "RexMacros", type: "RexExpoUnionMacro")

#else

@attached(
  member,
  names: named(init),
  named(_rexName),
  named(_rexVTable),
  named(_rexEvents),
  named(_eventDispatcher),
  named(_rexCreate)
)
@attached(memberAttribute)
@attached(extension, conformances: Sendable, RexModule)
// spike/node-host: the implementation adds the Node half (RexNodeMacros.swift), a peer named `_rexNode_<Class>`.
@attached(peer, names: prefixed(_rexVTable_), prefixed(_rexNode_))
public macro RexModule(_ name: String? = nil) = #externalMacro(module: "RexMacros", type: "RexNodeModuleMacro")

@attached(peer, names: arbitrary)
public macro Rex(_ jsName: String? = nil) = #externalMacro(module: "RexMacros", type: "RexMemberMacro")

@attached(member, names: named(init), named(rexEncode), named(_rexLayout))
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
@attached(member, names: named(init), named(rexEncode), named(_rexLayout))
@attached(
  extension,
  conformances: RexEncodable, RexDecodable, Sendable, RexNodeRepresentable,
  names: named(_rexNodeDecode), named(_rexNodeEncode)
)
public macro RexUnion() = #externalMacro(module: "RexMacros", type: "RexUnionMacro")

#endif
