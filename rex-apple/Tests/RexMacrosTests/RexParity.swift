import ExpoModulesMacrosCore
import Foundation
import RexMacrosCore
import SwiftDiagnostics
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacros

/// Every macro of Expo's plugin, as its tests and the compiler see them.
let expoSpecs: [String: MacroSpec] = Dictionary(
  uniqueKeysWithValues: ProvidedMacro.all.map { ($0.name, MacroSpec(type: $0.type, conformances: $0.conformances)) }
)

/// Expo's macros plus the Rex macros of a build with expo-modules-core, under the attribute names
/// that RexCore declares.
let rexExpoSpecs: [String: MacroSpec] = expoSpecs.merging(
  [
    "RexModule": MacroSpec(type: RexExpoModuleMacro.self, conformances: ["AnyModule", "Sendable", "RexModule"]),
    "Rex": MacroSpec(type: RexMemberMacro.self),
    "RexSpec": MacroSpec(type: RexExpoSpecMacro.self),
    "RexRecord": MacroSpec(type: RexExpoRecordMacro.self, conformances: ["Record", "RexEncodable", "RexDecodable", "Sendable"]),
    "RexUnion": MacroSpec(
      type: RexExpoUnionMacro.self,
      conformances: ["JavaScriptDecodable", "JavaScriptEncodable", "RexEncodable", "RexDecodable", "Sendable"]
    ),
  ],
  uniquingKeysWith: { $1 }
)

/// The Rex macros of a build without expo-modules-core.
let rexOnlySpecs: [String: MacroSpec] = [
  "RexModule": MacroSpec(type: RexModuleMacro.self, conformances: ["Sendable", "RexModule"]),
  "Rex": MacroSpec(type: RexMemberMacro.self),
  "RexSpec": MacroSpec(type: RexSpecMacro.self),
  "RexRecord": MacroSpec(type: RexRecordMacro.self, conformances: ["RexEncodable", "RexDecodable", "Sendable"]),
  "RexUnion": MacroSpec(type: RexUnionMacro.self, conformances: ["RexEncodable", "RexDecodable", "Sendable"]),
]

struct Expansion: Equatable {
  var source: String
  var diagnostics: [String]
}

/// Expands every macro of `specs` in `source`, as `assertMacroExpansion` does, and renders the
/// diagnostics with their positions in `source`.
func expand(_ source: String, specs: [String: MacroSpec]) -> Expansion {
  let tree = Parser.parse(source: source)
  let base = BasicMacroExpansionContext()
  let expanded = tree.expand(
    macroSpecs: specs,
    contextGenerator: { node in
      BasicMacroExpansionContext(sharingWith: base, lexicalContext: node.allMacroLexicalContexts())
    },
    indentationWidth: .spaces(2)
  )
  // Nodes that a macro received detached from the file are located through the context, as
  // `assertMacroExpansion` does.
  let diagnostics = base.diagnostics.map { diagnostic -> String in
    let location = base.location(for: diagnostic.position, anchoredAt: diagnostic.node, fileName: "test.swift")
    let fixIts = diagnostic.fixIts.map { fixIt in
      // The edits a Fix-It applies, whichever kind of change it was written with.
      fixIt.changes.compactMap { change -> String? in
        let anchor: Syntax
        switch change {
        case .replace(let oldNode, _): anchor = oldNode
        case .replaceLeadingTrivia(let token, _), .replaceTrailingTrivia(let token, _): anchor = Syntax(token)
        case .replaceText(_, _, let source): anchor = source
        default: return "child"
        }
        guard let edit = FixIt(message: fixIt.message, changes: [change]).edits.first else { return nil }
        let start = base.location(for: edit.range.lowerBound, anchoredAt: anchor, fileName: "test.swift")
        let trim = { (text: String) in text.trimmingCharacters(in: .whitespacesAndNewlines) }
        return "\(start.line):\(start.column) -> '\(trim(edit.replacement))'"
      }.joined(separator: ", ")
    }
    return "\(location.line):\(location.column) \(diagnostic.diagMessage.severity) \(diagnostic.message) [\(fixIts.joined(separator: "; "))]"
  }
  return Expansion(source: expanded.description, diagnostics: diagnostics.sorted())
}

/// The names of the members that the Rex half adds to a module.
let rexMemberNames: Set<String> = ["_rexName", "_rexEvents", "_rexInstalled", "_rexVTable", "_rexAttach", "_RexExpoModule", "_rexCreate", "_rexConnect"]

/// Removes the Rex half from an expansion, leaving what Expo's macros produced, with blank lines and
/// trailing spaces normalized.
func removingRexHalf(_ source: String) -> String {
  final class Remover: SyntaxRewriter {
    override func visit(_ node: MemberBlockItemListSyntax) -> MemberBlockItemListSyntax {
      let kept = node.filter { item in !isRexMember(item.decl) }
      return super.visit(MemberBlockItemListSyntax(kept))
    }

    override func visit(_ node: CodeBlockItemListSyntax) -> CodeBlockItemListSyntax {
      let kept = node.filter { item in
        guard let decl = item.item.as(DeclSyntax.self) else { return true }
        if let funcDecl = decl.as(FunctionDeclSyntax.self), funcDecl.name.text.hasPrefix("_rexVTable_") {
          return false
        }
        if let extensionDecl = decl.as(ExtensionDeclSyntax.self),
          extensionDecl.inheritanceClause?.inheritedTypes.contains(where: { ["RexModule", "RexEncodable"].contains(where: $0.type.trimmedDescription.contains) }) == true
        {
          return false
        }
        // Rex states `@unchecked Swift.Sendable` for a `Module` subclass, spelled so: Expo states `@unchecked Sendable` for the other modules.
        if let extensionDecl = decl.as(ExtensionDeclSyntax.self), extensionDecl.memberBlock.members.isEmpty,
          extensionDecl.inheritanceClause?.inheritedTypes.map(\.type.trimmedDescription) == ["@unchecked Swift.Sendable"]
        {
          return false
        }
        return true
      }
      return super.visit(CodeBlockItemListSyntax(kept))
    }

    func isRexMember(_ decl: DeclSyntax) -> Bool {
      if let varDecl = decl.as(VariableDeclSyntax.self),
        let name = varDecl.bindings.first?.pattern.as(IdentifierPatternSyntax.self)?.identifier.text
      {
        if rexMemberNames.contains(name) { return true }
        return name == "_eventDispatcher" && varDecl.bindings.first?.typeAnnotation?.type.trimmedDescription == "RexEventDispatcher"
      }
      if let funcDecl = decl.as(FunctionDeclSyntax.self) {
        return rexMemberNames.contains(funcDecl.name.text) || funcDecl.name.text == "rexEncode"
      }
      if let alias = decl.as(TypeAliasDeclSyntax.self) {
        return rexMemberNames.contains(alias.name.text)
      }
      if let initDecl = decl.as(InitializerDeclSyntax.self) {
        if ["rexFrom", "_detached"].contains(initDecl.signature.parameterClause.parameters.first?.firstName.text) { return true }
        return initDecl.signature.parameterClause.parameters.isEmpty
          && initDecl.modifiers.map(\.name.text) == ["nonisolated", "public", "required"]
          && initDecl.body?.statements.isEmpty == true
      }
      return false
    }
  }
  let rewritten = Remover(viewMode: .sourceAccurate).rewrite(Parser.parse(source: source))
  return normalized(rewritten.description)
}

func normalized(_ source: String) -> String {
  source.split(separator: "\n", omittingEmptySubsequences: false)
    .map { line in String(line.reversed().drop(while: { $0 == " " }).reversed()) }
    .filter { !$0.isEmpty }
    .joined(separator: "\n")
}

/// Every source of a module (a string literal holding `@ExpoModule`) passed to the expansion
/// assertions of Expo's own macro tests.
func expoModuleFixtures() -> [(file: String, line: Int, source: String)] {
  let testsDirectory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("../repos.gen/expo-modules-macros/apple/Tests/ExpoModulesMacrosTests").standardized
  let files = (try? FileManager.default.contentsOfDirectory(atPath: testsDirectory.path))?.sorted() ?? []
  var fixtures: [(String, Int, String)] = []
  for file in files where file.hasSuffix(".swift") {
    let path = testsDirectory.appendingPathComponent(file).path
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
    let tree = Parser.parse(source: text)
    let converter = SourceLocationConverter(fileName: file, tree: tree)
    final class Finder: SyntaxVisitor {
      var calls: [FunctionCallExprSyntax] = []
      override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        let name = node.calledExpression.trimmedDescription
        if name == "assertExpansion" || name == "assertMacroExpansion" {
          calls.append(node)
        }
        return .visitChildren
      }
    }
    let finder = Finder(viewMode: .sourceAccurate)
    finder.walk(tree)
    for call in finder.calls {
      guard let literal = call.arguments.first?.expression.as(StringLiteralExprSyntax.self),
        let value = literal.representedLiteralValue,
        value.range(of: bareExpoModule, options: .regularExpression) != nil
      else {
        continue
      }
      fixtures.append((file, call.startLocation(converter: converter).line, value))
    }
  }
  return fixtures
}

/// `@ExpoModule` written bare, not `@ExpoModulesCore.ExpoModule` (which a test macro system doesn't
/// expand) or the start of a longer name.
let bareExpoModule = #"@ExpoModule(?![A-Za-z0-9_.])"#
