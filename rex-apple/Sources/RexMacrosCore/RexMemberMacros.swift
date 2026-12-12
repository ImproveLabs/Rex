import ExpoModulesMacrosCore
import SwiftDiagnostics
import SwiftSyntax
import SwiftSyntaxBuilder
import SwiftSyntaxMacros

/// `@Rex` in a build with expo-modules-core: Expo's `@JS`, run by `JSMacro` itself on the member with
/// `@Rex` spelled `@JS` and inside its class with `@RexModule` spelled `@ExpoModule`. The Rust entry is
/// emitted by `@RexModule`.
public struct RexExpoMemberMacro: PeerMacro {
  public static func expansion(
    of node: AttributeSyntax,
    providingPeersOf declaration: some DeclSyntaxProtocol,
    in context: some MacroExpansionContext
  ) throws -> [DeclSyntax] {
    let rewrite = RexRewrite.member(declaration)
    let mapped = RexMappedContext(
      base: context,
      rewrites: [rewrite],
      lexicalContext: expoLexicalContext(context.lexicalContext)
    )
    let member = rewrite.rewritten.as(DeclSyntax.self)!
    guard let attribute = attribute(named: "JS", of: member) else {
      return []
    }
    return try JSMacro.expansion(of: attribute, providingPeersOf: member, in: mapped)
  }
}

/// `@Rex` in a build without expo-modules-core: a marker that `@RexModule` reads.
public struct RexMemberMacro: PeerMacro {
  public static func expansion(
    of node: AttributeSyntax,
    providingPeersOf declaration: some DeclSyntaxProtocol,
    in context: some MacroExpansionContext
  ) throws -> [DeclSyntax] {
    return []
  }
}

/// `@Event` in a build without expo-modules-core: Expo's `EventMacro` with its JavaScript
/// conformance assertion turned into a `RexEncodable` one. The getter it emits sends through
/// `self._eventDispatcher`, which `@RexModule` points at the module's `RexEventDispatcher`.
public struct RexEventMacro: AccessorMacro, PeerMacro {
  public static func expansion(
    of node: AttributeSyntax,
    providingAccessorsOf declaration: some DeclSyntaxProtocol,
    in context: some MacroExpansionContext
  ) throws -> [AccessorDeclSyntax] {
    return try EventMacro.expansion(of: node, providingAccessorsOf: declaration, in: context).map {
      replacingJavaScriptConformances(in: $0)
    }
  }

  public static func expansion(
    of node: AttributeSyntax,
    providingPeersOf declaration: some DeclSyntaxProtocol,
    in context: some MacroExpansionContext
  ) throws -> [DeclSyntax] {
    return try EventMacro.expansion(of: node, providingPeersOf: declaration, in: context).map {
      replacingJavaScriptConformances(in: $0)
    }
  }
}

private final class JavaScriptConformanceRewriter: SyntaxRewriter {
    override func visit(_ token: TokenSyntax) -> TokenSyntax {
      if case .identifier(let name) = token.tokenKind, name == "JavaScriptEncodable" || name == "JavaScriptDecodable" {
        return token.with(\.tokenKind, .identifier(name == "JavaScriptEncodable" ? "RexEncodable" : "RexDecodable"))
      }
      return token
    }
}

func replacingJavaScriptConformances<T: SyntaxProtocol>(in node: T) -> T {
  return JavaScriptConformanceRewriter(viewMode: .sourceAccurate).rewrite(node).cast(T.self)
}

// MARK: - Records

/// `@RexRecord` in a build with expo-modules-core: Expo's `@Record` expansion, by `RecordMacro`
/// itself, plus the binary encoding that Rust reads and writes.
public struct RexExpoRecordMacro: MemberMacro, ExtensionMacro {
  public static func expansion(
    of node: AttributeSyntax,
    providingMembersOf declaration: some DeclGroupSyntax,
    conformingTo protocols: [TypeSyntax],
    in context: some MacroExpansionContext
  ) throws -> [DeclSyntax] {
    let rewrite = RexRewrite.type(declaration, renaming: ["RexRecord": "Record"])
    let mapped = RexMappedContext(base: context, rewrites: [rewrite])
    let rewritten = rewrite.rewritten.asProtocol((any DeclGroupSyntax).self)!
    let recordAttribute = attribute(named: "Record", of: rewritten)!
    var members = try RecordMacro.expansion(
      of: recordAttribute,
      providingMembersOf: rewritten,
      conformingTo: protocols,
      in: mapped
    )
    if let structDecl = declaration.as(StructDeclSyntax.self) {
      diagnoseUntypedFields(structDecl, in: context)
      members += rexRecordMembers(recordModel(structDecl))
    }
    return members
  }

  public static func expansion(
    of node: AttributeSyntax,
    attachedTo declaration: some DeclGroupSyntax,
    providingExtensionsOf type: some TypeSyntaxProtocol,
    conformingTo protocols: [TypeSyntax],
    in context: some MacroExpansionContext
  ) throws -> [ExtensionDeclSyntax] {
    let rewrite = RexRewrite.type(declaration, renaming: ["RexRecord": "Record"])
    let mapped = RexMappedContext(base: context, rewrites: [rewrite])
    let rewritten = rewrite.rewritten.asProtocol((any DeclGroupSyntax).self)!
    let recordAttribute = attribute(named: "Record", of: rewritten)!
    let rexProtocols: Set<String> = ["RexEncodable", "RexDecodable", "Sendable"]
    var extensions = try RecordMacro.expansion(
      of: recordAttribute,
      attachedTo: rewritten,
      providingExtensionsOf: type,
      conformingTo: protocols.filter { !rexProtocols.contains($0.trimmedDescription) },
      in: mapped
    )
    extensions += rexRecordExtensions(for: type, conformingTo: protocols)
    return extensions
  }
}

/// `@RexRecord` in a build without expo-modules-core: the initializers that Expo's `@Record` gives a
/// record (computed by `RecordMacro` itself), plus the binary encoding.
public struct RexRecordMacro: MemberMacro, ExtensionMacro {
  public static func expansion(
    of node: AttributeSyntax,
    providingMembersOf declaration: some DeclGroupSyntax,
    conformingTo protocols: [TypeSyntax],
    in context: some MacroExpansionContext
  ) throws -> [DeclSyntax] {
    let rewrite = RexRewrite.type(declaration, renaming: ["RexRecord": "Record"])
    let mapped = RexMappedContext(base: context, rewrites: [rewrite])
    let rewritten = rewrite.rewritten.asProtocol((any DeclGroupSyntax).self)!
    let recordAttribute = attribute(named: "Record", of: rewritten)!
    // Expo's initializers (`init()` and the memberwise one) don't touch JavaScript; the rest does.
    var members = try RecordMacro.expansion(
      of: recordAttribute,
      providingMembersOf: rewritten,
      conformingTo: [],
      in: mapped
    ).filter { $0.is(InitializerDeclSyntax.self) }
    if let structDecl = declaration.as(StructDeclSyntax.self) {
      diagnoseUntypedFields(structDecl, in: context)
      members += rexRecordMembers(recordModel(structDecl))
    }
    return members
  }

  public static func expansion(
    of node: AttributeSyntax,
    attachedTo declaration: some DeclGroupSyntax,
    providingExtensionsOf type: some TypeSyntaxProtocol,
    conformingTo protocols: [TypeSyntax],
    in context: some MacroExpansionContext
  ) throws -> [ExtensionDeclSyntax] {
    return rexRecordExtensions(for: type, conformingTo: protocols)
  }
}

func rexRecordMembers(_ record: RexRecordModel) -> [DeclSyntax] {
  let encodes = record.fields.map { "self.\($0.name).rexEncode(into: &writer)" }.joined(separator: "\n")
  let decodes = record.fields.map { "self.\($0.name) = try _rexDecode(&reader)" }.joined(separator: "\n")
  let nested = record.fields.map { " + _rexLayoutOf((\($0.type)).self)" }.joined()
  return [
    """
    nonisolated public static var _rexLayout: [String] {
      [\(literal: layout(of: record))]\(raw: nested)
    }
    """,
    """
    nonisolated public func rexEncode(into writer: inout RexWriter) {
      \(raw: encodes)
    }
    """,
    """
    nonisolated public init(rexFrom reader: inout RexReader) throws(RexDecodeError) {
      \(raw: decodes)
    }
    """,
  ]
}

func rexRecordExtensions(for type: some TypeSyntaxProtocol, conformingTo protocols: [TypeSyntax]) -> [ExtensionDeclSyntax] {
  let names = protocols.map(\.trimmedDescription)
  var conformances: [String] = []
  if names.contains("RexEncodable") { conformances.append("nonisolated RexEncodable") }
  if names.contains("RexDecodable") { conformances.append("nonisolated RexDecodable") }
  if names.contains("Sendable") { conformances.append("Sendable") }
  guard !conformances.isEmpty else {
    return []
  }
  return [
    DeclSyntax("extension \(type.trimmed): \(raw: conformances.joined(separator: ", ")) {}").cast(ExtensionDeclSyntax.self)
  ]
}

/// A field of a `@RexRecord` without a written type is an error, naming the field (`untypedRecordFields`).
func diagnoseUntypedFields(_ structDecl: StructDeclSyntax, in context: some MacroExpansionContext) {
  for field in untypedRecordFields(structDecl) {
    context.diagnose(
      Diagnostic(
        node: field.binding,
        message: RexDiagnostic(untypedRecordFieldMessage(field.name, record: structDecl.name.text), id: "rex-record-untyped-field")
      )
    )
  }
  // A platform object crosses to Rust only by itself (DESIGN.md, "Platform objects").
  for field in recordModel(structDecl).fields {
    guard let node = firstSharedRef(in: TypeSyntax(stringLiteral: field.type)) else { continue }
    context.diagnose(
      Diagnostic(
        node: structDecl.name,
        message: RexDiagnostic(
          "@RexRecord '\(structDecl.name.text)': the field '\(field.name)' is a '\(node.trimmedDescription)', which can't cross to Rust inside a record: pass the platform object by itself, as a parameter, result or payload",
          id: "rex-record-shared-ref"
        )
      )
    )
  }
}
