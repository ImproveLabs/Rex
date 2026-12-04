import ExpoModulesMacrosCore
import SwiftBasicFormat
import SwiftDiagnostics
import SwiftParser
import SwiftParserDiagnostics
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacros

/// Expands the macros of the plugin in one source file in process, with the same swift-syntax
/// machinery as `assertMacroExpansion`. The macros only read the syntax tree, so the generated code
/// is what the compiler gets, except for the names from `makeUniqueName`. The compiler also skips the
/// extension conformances that a type already has; the macros check the inheritance clause for that
/// too, so the result differs only when a conformance is inherited from somewhere else.
///
/// Without `symbols`, it returns one expansion of the whole file. Otherwise it returns one expansion
/// for each symbol declared in the file, and only the diagnostics inside those declarations:
///
/// - A type (`MyModule`, `MyModule.Options`): the expanded type and the extensions that its macros
///   add.
/// - A member (`MyModule.greet`, `MyModule.init`): the expanded type that declares it, with only the
///   declarations of that name (all overloads). The member macros of the type then generate only the
///   code for that member. A macro that reads other members (for example to find a name collision)
///   can generate a little differently than for the whole type.
///
/// A symbol that the file doesn't declare is left out of the expansions.
///
/// `@JSClass` reads `ExpandHints.current` to tell a subclass from a root, and a shared object from a
/// class that can have the macro. The caller sets it for all the files that it expands; otherwise it
/// comes from this file.
public func expandMacros(source: String, file: String, symbols: [String]) -> ExpandedFile {
  expandMacros(tree: Parser.parse(source: source), file: file, symbols: symbols)
}

/// Expands the macros in an already-parsed syntax tree, reusing `ExpandHints.current` when set or
/// computing single-file hints otherwise.
func expandMacros(tree: SourceFileSyntax, file: String, symbols: [String]) -> ExpandedFile {
  guard ExpandHints.current != nil else {
    return ExpandHints.$current.withValue(expandHints(in: [tree])) {
      expandMacrosWithHints(tree: tree, file: file, symbols: symbols)
    }
  }
  return expandMacrosWithHints(tree: tree, file: file, symbols: symbols)
}

/// The `ExpandHints` of the classes in `trees`. The superclass of a class is found by its name in the
/// scope of the class, as Swift does (`scopedLookup`). A class that inherits `SharedObject`,
/// `SharedRef`, or `AnySharedObject` (with or without module qualifiers, in any position of its
/// inheritance clause) is treated as below that base, also when a file declares a type of that name.
/// A class that directly conforms to `AnyJavaScriptClass` provides a JavaScript class to its
/// subclasses without being a shared object.
///
/// - `jsSubclassNames` holds the classes whose superclass is a base, conforms to `AnyJavaScriptClass`,
///   has `@JSClass` or `@SharedObject`, or is in the set, also through classes without a macro.
/// - `sharedObjectSubclassNames` holds the classes whose superclass is a base, has `@SharedObject`, or
///   is in the set.
func expandHints(in trees: [SourceFileSyntax]) -> ExpandHints {
  let collector = ClassCollector(viewMode: .sourceAccurate)
  for tree in trees {
    collector.walk(tree)
  }
  let names = Dictionary(collector.classes.map { ($0.name, $0.name) }, uniquingKeysWith: { name, _ in name })
  let links = collector.classes.map { declaration -> ClassLink in
    if declaration.inheritsSharedObjectBase {
      return ClassLink(
        name: declaration.name,
        macros: declaration.macros,
        inheritsJSClassProtocol: declaration.inheritsJSClassProtocol,
        superclass: .base
      )
    }
    guard let spelling = declaration.superclass else {
      return ClassLink(
        name: declaration.name,
        macros: declaration.macros,
        inheritsJSClassProtocol: declaration.inheritsJSClassProtocol,
        superclass: nil
      )
    }
    let scope = declaration.name.split(separator: ".").dropLast().joined(separator: ".")
    return ClassLink(
      name: declaration.name,
      macros: declaration.macros,
      inheritsJSClassProtocol: declaration.inheritsJSClassProtocol,
      superclass: scopedLookup(spelling, in: scope, entries: names).map(ClassLink.Superclass.declared)
    )
  }
  return ExpandHints(
    jsSubclassNames: subclassNames(of: ["JSClass", "SharedObject"], includeJSClassProtocol: true, in: links),
    sharedObjectSubclassNames: subclassNames(of: ["SharedObject"], includeJSClassProtocol: false, in: links)
  )
}

/// The unqualified names of superclasses reachable from `@JSClass` classes in `trees` that aren't
/// declared in `trees` under their written spelling. Used by `expand` and `fix` to load skipped
/// plain-class files before computing `ExpandHints`.
func unresolvedSuperclassNames(in trees: [SourceFileSyntax]) -> Set<String> {
  let collector = ClassCollector(viewMode: .sourceAccurate)
  for tree in trees {
    collector.walk(tree)
  }
  let byName = Dictionary(grouping: collector.classes, by: \.name)
  var queue = collector.classes.filter { $0.macros.contains("JSClass") }
  var visited: Set<String> = []
  var missing: Set<String> = []
  var index = 0
  while index < queue.count {
    let declaration = queue[index]
    index += 1
    if declaration.inheritsSharedObjectBase {
      continue
    }
    guard let spelling = declaration.superclass,
      !jsClassProtocolNames.contains(spelling.split(separator: ".").last.map(String.init) ?? spelling)
    else {
      continue
    }
    let scope = declaration.name.split(separator: ".").dropLast().joined(separator: ".")
    var targets = scopedLookup(spelling, in: scope, entries: byName, dropsQualifiers: false)
    if targets == nil {
      if let trailing = spelling.split(separator: ".").last {
        missing.insert(String(trailing))
      }
      targets = scopedLookup(spelling, in: scope, entries: byName)
    }
    if let targets {
      for target in targets where visited.insert(target.name).inserted {
        queue.append(contentsOf: byName[target.name] ?? [])
      }
    }
  }
  return missing
}

/// The base classes and the protocol of the shared objects, matching `JSClassMacro`.
/// `ViewState<...>` is checked separately via `inheritsViewState(_:)` so a non-generic type named
/// `ViewState` isn't treated as a shared object base.
private let sharedObjectBaseNames: Set<String> = ["SharedObject", "SharedRef", "AnySharedObject"]

/// The protocol whose direct conformance gives a class a JavaScript class without making it a
/// shared object.
private let jsClassProtocolNames: Set<String> = ["AnyJavaScriptClass"]

/// A class of the expanded files with the class that its superclass names.
private struct ClassLink {
  enum Superclass {
    /// `SharedObject`, `SharedRef`, or `AnySharedObject`.
    case base
    /// A class of the expanded files, by its qualified name.
    case declared(String)
  }

  let name: String
  let macros: Set<String>
  let inheritsJSClassProtocol: Bool

  /// `nil` when the class names no superclass, or one that the expanded files don't declare.
  let superclass: Superclass?
}

/// The names of the classes whose superclass is a base or is in the chain of `macros`: a class with one
/// of `macros`, a base, or a class whose superclass is in the chain, directly or through the other
/// classes.
private func subclassNames(
  of macros: Set<String>,
  includeJSClassProtocol: Bool,
  in links: [ClassLink]
) -> Set<String> {
  var chain = Set(
    links.filter {
      !$0.macros.isDisjoint(with: macros) || (includeJSClassProtocol && $0.inheritsJSClassProtocol)
    }.map(\.name)
  )
  let superclassIsInChain = { (link: ClassLink) -> Bool in
    switch link.superclass {
    case .base: true
    case .declared(let name): chain.contains(name)
    case nil: false
    }
  }
  var remaining = links.filter { !chain.contains($0.name) }
  while true {
    let found = remaining.filter(superclassIsInChain)
    guard !found.isEmpty else {
      return Set(links.filter(superclassIsInChain).map(\.name))
    }
    chain.formUnion(found.map(\.name))
    remaining.removeAll { chain.contains($0.name) }
  }
}

/// The classes of a file, also nested ones, by their qualified names, with the superclass that they
/// name (the first type of the clause, which may be a protocol) and the names of their attributes.
private final class ClassCollector: SyntaxVisitor {
  struct Class {
    let name: String
    let superclass: String?
    let inheritsSharedObjectBase: Bool
    let inheritsJSClassProtocol: Bool
    let macros: Set<String>
  }

  private(set) var classes: [Class] = []

  override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
    classes.append(
      Class(
        name: ExpandHints.qualifiedName(of: node, in: sequence(first: Syntax(node), next: \.parent).dropFirst()),
        superclass: ExpandHints.superclassSpelling(of: node),
        inheritsSharedObjectBase: inheritsAny(node, names: sharedObjectBaseNames) || inheritsViewState(node),
        inheritsJSClassProtocol: inheritsAny(node, names: jsClassProtocolNames),
        macros: Set(node.attributes.compactMap { $0.as(AttributeSyntax.self).map(attributeName(of:)) })
      )
    )
    return .visitChildren
  }
}

private func inheritsAny(_ classDecl: ClassDeclSyntax, names: Set<String>) -> Bool {
  guard let inherited = classDecl.inheritanceClause?.inheritedTypes else {
    return false
  }
  return inherited.contains { typeMatchesAny($0.type, names: names) }
}

private func inheritsViewState(_ classDecl: ClassDeclSyntax) -> Bool {
  guard let inherited = classDecl.inheritanceClause?.inheritedTypes else {
    return false
  }
  return inherited.contains { typeIsViewState($0.type) }
}

private func typeIsViewState(_ type: TypeSyntax) -> Bool {
  if let attributed = type.as(AttributedTypeSyntax.self) {
    return typeIsViewState(attributed.baseType)
  }
  if let tuple = type.as(TupleTypeSyntax.self),
    tuple.elements.count == 1,
    let element = tuple.elements.first,
    element.firstName == nil || element.firstName?.tokenKind == .wildcard
  {
    return typeIsViewState(element.type)
  }
  if let composition = type.as(CompositionTypeSyntax.self) {
    return composition.elements.contains { typeIsViewState($0.type) }
  }
  if let identifier = type.as(IdentifierTypeSyntax.self) {
    return withoutBackticks(identifier.name.text) == "ViewState" && identifier.genericArgumentClause != nil
  }
  if let member = type.as(MemberTypeSyntax.self),
    let base = member.baseType.as(IdentifierTypeSyntax.self),
    withoutBackticks(base.name.text) == "ExpoModulesCore"
  {
    return withoutBackticks(member.name.text) == "ViewState" && member.genericArgumentClause != nil
  }
  return false
}

private func typeMatchesAny(_ type: TypeSyntax, names: Set<String>) -> Bool {
  if let attributed = type.as(AttributedTypeSyntax.self) {
    return typeMatchesAny(attributed.baseType, names: names)
  }
  if let tuple = type.as(TupleTypeSyntax.self),
    tuple.elements.count == 1,
    let element = tuple.elements.first,
    element.firstName == nil || element.firstName?.tokenKind == .wildcard
  {
    return typeMatchesAny(element.type, names: names)
  }
  if let composition = type.as(CompositionTypeSyntax.self) {
    return composition.elements.contains { typeMatchesAny($0.type, names: names) }
  }
  if let identifier = type.as(IdentifierTypeSyntax.self) {
    return names.contains(withoutBackticks(identifier.name.text))
  }
  if let member = type.as(MemberTypeSyntax.self) {
    return names.contains(withoutBackticks(member.name.text))
  }
  return false
}

private func expandMacrosWithHints(tree: SourceFileSyntax, file: String, symbols: [String]) -> ExpandedFile {
  let converter = SourceLocationConverter(fileName: file, tree: tree)
  let (expanded, context, rewrittenTree, sourceMap, rebuiltMacroNodes) = expand(tree, file: file)

  var diagnostics = ParseDiagnosticsGenerator.diagnostics(for: tree).map { diagnostic in
    var result = expansionDiagnostic(diagnostic) { position, _ in converter.location(for: position) }
    result.utf8Offset = diagnostic.position.utf8Offset
    return result
  }
  let originalDeclarations = OriginalDeclarations(rewrittenTree)
  let rebuiltMacroExpansions = RebuiltMacroExpansions(
    nodes: rebuiltMacroNodes,
    originalDeclarations: originalDeclarations
  )
  diagnostics += context.diagnostics.map { diagnostic in
    let rewrittenOffset = { (position: AbsolutePosition, node: Syntax) -> Int in
      let original = originalDeclarations.position(of: position, in: node) {
        context.location(for: node.root.position, anchoredAt: node, fileName: file).offset
      }
      if let original {
        return original.utf8Offset
      }
      let mappedOffset = context.location(for: position, anchoredAt: node, fileName: file).offset
      if context.location(of: node, at: .afterLeadingTrivia, filePathMode: .filePath) == nil,
        let original = rebuiltMacroExpansions.position(of: position, in: node, mappedOffset: mappedOffset)
      {
        return original.utf8Offset
      }
      return mappedOffset
    }
    let originalOffset = { (position: AbsolutePosition, node: Syntax) -> Int in
      sourceMap.originalOffsetBefore(rewrittenOffset(position, node))
    }
    let location = { (position: AbsolutePosition, node: Syntax) -> SourceLocation in
      converter.location(for: AbsolutePosition(utf8Offset: originalOffset(position, node)))
    }
    var result = expansionDiagnostic(diagnostic, location: location)
    result.utf8Offset = originalOffset(diagnostic.position, diagnostic.node)
    result.fixItEdits = diagnostic.fixIts.map { fixIt in
      originalEdits(of: fixIt, sourceMap: sourceMap, offset: rewrittenOffset) ?? []
    }
    return result
  }
  diagnostics.sort { ($0.line, $0.column) < ($1.line, $1.column) }

  guard !symbols.isEmpty else {
    return ExpandedFile(
      file: file,
      expansions: [Expansion(symbol: nil, source: expanded.description)],
      diagnostics: diagnostics
    )
  }

  let declarations = SymbolIndex(tree).declarations
  var expansions: [Expansion] = []
  var offsetRanges: [ClosedRange<Int>] = []
  for symbol in symbols {
    let types = declarations.filter { $0.path == symbol && $0.kind == .type }
    let members = declarations.filter { $0.path == symbol && $0.kind == .member }

    if !types.isEmpty {
      let source = render(typePath: symbol, in: expanded, original: tree) { index, _ in
        index.filter { $0.path == symbol && $0.kind == .type }.map(\.node)
      }
      expansions.append(Expansion(symbol: symbol, source: source))
      offsetRanges += types.map { offsetRange(of: $0.node) }
    } else if !members.isEmpty {
      let pruned = MemberPruner(
        parents: Set(members.compactMap(\.parent?.id)),
        kept: Set(members.map(\.node.id))
      )
      .rewrite(tree)
      guard let prunedTree = pruned.as(SourceFileSyntax.self) else {
        continue
      }
      let parentPath = String(symbol[..<(symbol.lastIndex(of: ".") ?? symbol.startIndex)])
      // Record which parent declarations of `parentPath` held the member before expansion, so a
      // macro-synthesized member of the same name (such as `@Record`'s `init`) on an unpruned
      // primary type does not pull that type or its synthesized extensions into the output.
      let prunedDeclarations = SymbolIndex(prunedTree).declarations
      let matchedParentIDs = Set(
        prunedDeclarations
          .filter { $0.path == symbol && $0.kind == .member }
          .compactMap(\.parent?.id)
      )
      let originalParents = prunedDeclarations.filter {
        $0.path == parentPath && ($0.kind == .type || $0.kind == .extension)
      }
      let selectedOrdinals = Set(
        originalParents.enumerated().compactMap { index, declaration in
          matchedParentIDs.contains(declaration.node.id) ? index : nil
        }
      )
      let includesTypeDeclaration = originalParents.contains {
        $0.kind == .type && matchedParentIDs.contains($0.node.id)
      }
      let (prunedExpansion, _, _, _, _) = expand(prunedTree, file: file)
      let source = render(
        typePath: parentPath,
        in: prunedExpansion,
        original: prunedTree,
        includeAddedExtensions: includesTypeDeclaration
      ) { index, addedExtensionIDs in
        let expandedParents = index.filter {
          $0.path == parentPath && ($0.kind == .type || $0.kind == .extension)
            && !addedExtensionIDs.contains($0.node.id)
        }
        return expandedParents.enumerated().compactMap { index, declaration in
          selectedOrdinals.contains(index) ? declaration.node : nil
        }
      }
      expansions.append(Expansion(symbol: symbol, source: source))
      offsetRanges += members.map { offsetRange(of: $0.node) }
    }
  }

  return ExpandedFile(
    file: file,
    expansions: expansions,
    diagnostics: diagnostics.filter { diagnostic in
      guard let offset = diagnostic.utf8Offset else {
        return false
      }
      return offsetRanges.contains { $0.contains(offset) }
    }
  )
}

/// Expands every macro of the plugin in `tree`. `SwiftSyntaxMacroExpansion` resolves attached macros
/// only by `IdentifierTypeSyntax`, so `@ExpoModulesCore.<Macro>` attributes are unqualified before
/// expansion and offsets are mapped back through `sourceMap`.
private func expand(
  _ tree: SourceFileSyntax,
  file: String
) -> (
  expanded: Syntax,
  context: BasicMacroExpansionContext,
  rewrittenTree: SourceFileSyntax,
  sourceMap: RewrittenSourceMap,
  rebuiltMacroNodes: [Syntax]
) {
  let specs = Dictionary(
    uniqueKeysWithValues: ProvidedMacro.all.map {
      ($0.name, MacroSpec(type: $0.type, conformances: $0.conformances))
    }
  )
  let (rewrittenTree, sourceMap) = unqualifiedMacroTree(for: tree, macroNames: Set(specs.keys))
  let context = BasicMacroExpansionContext(
    sourceFiles: [rewrittenTree: .init(moduleName: "ExpandedModule", fullFilePath: file)]
  )
  // The freestanding macros that the macro system expands in a member that it rebuilt, which isn't in
  // the tree of the file (see `RebuiltMacroExpansions`). The context generator gets the node before the
  // macro system detaches it.
  let rebuiltMacroNodes = SyntaxNodes()
  let fileRoot = Syntax(rewrittenTree)
  let expanded = rewrittenTree.expand(
    macroSpecs: specs,
    contextGenerator: { node in
      if node.asProtocol(FreestandingMacroExpansionSyntax.self) != nil, node.root != fileRoot {
        rebuiltMacroNodes.nodes.append(node)
      }
      return BasicMacroExpansionContext(sharingWith: context, lexicalContext: node.allMacroLexicalContexts())
    },
    // The generated code follows the indentation of the file.
    indentationWidth: BasicFormat.inferIndentation(of: rewrittenTree) ?? .spaces(2)
  )
  return (expanded, context, rewrittenTree, sourceMap, rebuiltMacroNodes.nodes)
}

/// Syntax nodes that the context generator of the macro system collects.
private final class SyntaxNodes {
  var nodes: [Syntax] = []
}

/// Rewrites `@ExpoModulesCore.<Macro>` attributes (including generic ones like
/// `@ExpoModulesCore.ExpoView<Props>`) to `@<Macro>` so `SwiftSyntaxMacroExpansion` dispatches them,
/// and returns a map back to the original UTF-8 offsets.
private func unqualifiedMacroTree(
  for tree: SourceFileSyntax,
  macroNames: Set<String>
) -> (SourceFileSyntax, RewrittenSourceMap) {
  let rewriter = QualifiedMacroAttributeRewriter(macroNames: macroNames, rootOffset: tree.position.utf8Offset)
  let rewritten = rewriter.rewrite(tree)
  guard !rewriter.rawDeletions.isEmpty, let rewrittenFile = rewritten.as(SourceFileSyntax.self) else {
    return (tree, RewrittenSourceMap(deletions: []))
  }
  return (rewrittenFile, RewrittenSourceMap(rawDeletions: rewriter.rawDeletions))
}

private final class QualifiedMacroAttributeRewriter: SyntaxRewriter {
  struct RawDeletion {
    let originalOffset: Int
    let removedBytes: [UInt8]
  }

  private let macroNames: Set<String>
  private let rootOffset: Int
  private(set) var rawDeletions: [RawDeletion] = []

  init(macroNames: Set<String>, rootOffset: Int) {
    self.macroNames = macroNames
    self.rootOffset = rootOffset
    super.init(viewMode: .sourceAccurate)
  }

  override func visit(_ node: AttributeSyntax) -> AttributeSyntax {
    let matchedOriginal: RawDeletion?
    if node.parent?.parent?.is(DeclSyntax.self) == true,
      let member = node.attributeName.as(MemberTypeSyntax.self),
      member.baseType.as(IdentifierTypeSyntax.self)?.name.text == macrosModuleName,
      macroNames.contains(member.name.text)
    {
      let memberBytes = Array(member.description.utf8)
      let start = member.positionAfterSkippingLeadingTrivia.utf8Offset - member.position.utf8Offset
      let end = member.name.positionAfterSkippingLeadingTrivia.utf8Offset - member.position.utf8Offset
      matchedOriginal = RawDeletion(
        originalOffset: member.positionAfterSkippingLeadingTrivia.utf8Offset - rootOffset,
        removedBytes: Array(memberBytes[start..<end])
      )
    } else {
      matchedOriginal = nil
    }
    if let matchedOriginal {
      rawDeletions.append(matchedOriginal)
    }
    let visited = super.visit(node)
    guard matchedOriginal != nil, let member = visited.attributeName.as(MemberTypeSyntax.self) else {
      return visited
    }
    let unqualified = IdentifierTypeSyntax(
      name: member.name.with(\.leadingTrivia, member.leadingTrivia),
      genericArgumentClause: member.genericArgumentClause
    )
    return visited.with(\.attributeName, TypeSyntax(unqualified))
  }
}

/// Maps UTF-8 offsets and replaced ranges from a tree whose `@ExpoModulesCore.` macro prefixes were
/// stripped back to the original source file.
private struct RewrittenSourceMap {
  struct Deletion {
    let rewrittenOffset: Int
    let removedBytes: [UInt8]
  }

  let deletions: [Deletion]

  init(deletions: [Deletion]) {
    self.deletions = deletions
  }

  init(rawDeletions: [QualifiedMacroAttributeRewriter.RawDeletion]) {
    var cumulativeRemoved = 0
    self.deletions = rawDeletions.map { raw in
      let deletion = Deletion(
        rewrittenOffset: raw.originalOffset - cumulativeRemoved,
        removedBytes: raw.removedBytes
      )
      cumulativeRemoved += raw.removedBytes.count
      return deletion
    }
  }

  /// The original UTF-8 offset of `rewrittenOffset`, landing before any prefix deleted at that point.
  func originalOffsetBefore(_ rewrittenOffset: Int) -> Int {
    var offset = rewrittenOffset
    for deletion in deletions where deletion.rewrittenOffset < rewrittenOffset {
      offset += deletion.removedBytes.count
    }
    return offset
  }

  /// The original UTF-8 offset of `rewrittenOffset`, landing after any prefix deleted at that point.
  func originalOffsetAfter(_ rewrittenOffset: Int) -> Int {
    var offset = rewrittenOffset
    for deletion in deletions where deletion.rewrittenOffset <= rewrittenOffset {
      offset += deletion.removedBytes.count
    }
    return offset
  }

  /// The first deletion point strictly after `rewrittenOffset`, if any.
  func nextDeletionOffset(strictlyAfter rewrittenOffset: Int) -> Int? {
    deletions.first { $0.rewrittenOffset > rewrittenOffset }?.rewrittenOffset
  }

  /// Re-inserts any stripped prefixes whose deletion point falls strictly inside `range` into `bytes`.
  func restoringDeletions(in bytes: [UInt8], range: Range<Int>) -> [UInt8] {
    let inside = deletions.filter { range.lowerBound < $0.rewrittenOffset && $0.rewrittenOffset < range.upperBound }
    guard !inside.isEmpty else {
      return bytes
    }
    var result: [UInt8] = []
    result.reserveCapacity(bytes.count + inside.reduce(0) { $0 + $1.removedBytes.count })
    var cursor = 0
    for deletion in inside {
      let split = deletion.rewrittenOffset - range.lowerBound
      result.append(contentsOf: bytes[cursor..<split])
      result.append(contentsOf: deletion.removedBytes)
      cursor = split
    }
    result.append(contentsOf: bytes[cursor...])
    return result
  }
}

/// The dotted type path of `type` with backticks stripped from each component, so
/// `` `Outer`.`Default` `` becomes `Outer.Default`.
private func symbolTypePath(of type: TypeSyntax) -> String {
  if let identifier = type.as(IdentifierTypeSyntax.self) {
    return withoutBackticks(identifier.name.text)
  }
  if let member = type.as(MemberTypeSyntax.self) {
    return "\(symbolTypePath(of: member.baseType)).\(withoutBackticks(member.name.text))"
  }
  return withoutBackticks(type.trimmedDescription)
}

/// The expanded declarations that `select` picks from the symbols of `expanded`, each without the
/// indentation of its nesting, followed by the extensions that the extension macros add for the type
/// at `typePath` when `includeAddedExtensions` is `true`.
private func render(
  typePath: String,
  in expanded: Syntax,
  original: SourceFileSyntax,
  includeAddedExtensions: Bool = true,
  select: ([SymbolDeclaration], Set<SyntaxIdentifier>) -> [Syntax]
) -> String {
  // The macro system adds the extensions after the expanded statements of the file, with the type
  // name as the macro got it (qualified for a nested type). So they are the last statements, after
  // the extensions that already end the file.
  let statements = expanded.as(SourceFileSyntax.self)?.statements ?? []
  let addedCount =
    trailingExtensions(of: statements).count - trailingExtensions(of: original.statements).count
  let allAddedExtensions = Array(trailingExtensions(of: statements).suffix(max(addedCount, 0)))
  let addedExtensionIDs = Set(allAddedExtensions.map(\.id))
  let declarations = select(SymbolIndex(expanded).declarations, addedExtensionIDs)
  let addedExtensions =
    includeAddedExtensions
    ? allAddedExtensions.filter { symbolTypePath(of: $0.extendedType) == typePath }
    : []
  let nodes = declarations + addedExtensions.map(Syntax.init)
  return nodes.map(withoutNestingIndentation).joined(separator: "\n\n") + "\n"
}

/// The extensions at the end of `statements`, up to the last statement that isn't one.
private func trailingExtensions(of statements: CodeBlockItemListSyntax) -> [ExtensionDeclSyntax] {
  var extensions: [ExtensionDeclSyntax] = []
  for item in statements.reversed() {
    guard let extensionDecl = item.item.as(ExtensionDeclSyntax.self) else {
      break
    }
    extensions.insert(extensionDecl, at: 0)
  }
  return extensions
}

/// The source of `node` without its leading trivia, and with the indentation of its first line
/// removed from all the lines.
private func withoutNestingIndentation(_ node: Syntax) -> String {
  var indentation = ""
  for piece in node.leadingTrivia.pieces {
    switch piece {
    case .newlines, .carriageReturns, .carriageReturnLineFeeds:
      indentation = ""
    case .spaces(let count):
      indentation += String(repeating: " ", count: count)
    case .tabs(let count):
      indentation += String(repeating: "\t", count: count)
    default:
      break
    }
  }
  let lines = node.trimmedDescription.split(separator: "\n", omittingEmptySubsequences: false)
  return lines.enumerated().map { index, line in
    index > 0 && line.hasPrefix(indentation) ? String(line.dropFirst(indentation.count)) : String(line)
  }
  .joined(separator: "\n")
}

/// The UTF-8 byte range of `node` in the original file, from its attributes to its closing token.
private func offsetRange(of node: Syntax) -> ClosedRange<Int> {
  let start = node.positionAfterSkippingLeadingTrivia.utf8Offset
  let end = max(start, node.endPositionBeforeTrailingTrivia.utf8Offset)
  return start...end
}

/// Extracts the stable diagnostic identifier from structured Expo macro diagnostics.
private func expoDiagnosticID(from message: any DiagnosticMessage) -> String? {
  guard let expo = message as? any ExpoDiagnosticMessage, !expo.id.isEmpty else {
    return nil
  }
  return expo.id
}

private func expansionDiagnostic(
  _ diagnostic: Diagnostic,
  location: (AbsolutePosition, Syntax) -> SourceLocation
) -> ExpansionDiagnostic {
  let start = location(diagnostic.position, diagnostic.node)
  return ExpansionDiagnostic(
    id: expoDiagnosticID(from: diagnostic.diagMessage),
    severity: severity(diagnostic.diagMessage.severity),
    message: diagnostic.message,
    line: start.line,
    column: start.column,
    notes: diagnostic.notes.map { note in
      let noteStart = location(note.position, note.node)
      return ExpansionNote(message: note.message, line: noteStart.line, column: noteStart.column)
    },
    fixIts: diagnostic.fixIts.map(\.message.message)
  )
}

/// The edits of `fixIt` in the original file, or `nil` when one of them isn't in the tree of the node
/// that it changes. `offset` maps a position in the tree of a node to its UTF-8 offset in the original
/// file.
///
/// A Fix-It that replaces a node replaces all of it, but the tree that a macro gets isn't always the
/// original declaration: in a module, a `@JS` member also has the attributes that `@ExpoModule` adds.
/// So each edit is reduced to the bytes that it changes, for example the `async ` that it inserts
/// into a signature, which are in the original file too. The macro system detaches the attribute
/// from the declaration, so a change has its own tree, which can differ from the diagnostic's.
private func originalEdits(
  of fixIt: FixIt,
  sourceMap: RewrittenSourceMap,
  offset: (AbsolutePosition, Syntax) -> Int
) -> [ExpansionEdit]? {
  // The edit of each change in the tree of its node. `FixIt.edits` drops an edit that overlaps an
  // earlier one; this applies the same rule.
  var changes: [(edit: SourceEdit, node: Syntax)] = []
  for change in fixIt.changes {
    guard let edit = FixIt(message: fixIt.message, changes: [change]).edits.first else {
      continue
    }
    let node = changedNode(change)
    if !changes.contains(where: { $0.node.root.id == node.root.id && $0.edit.range.overlaps(edit.range) }) {
      changes.append((edit, node))
    }
  }

  var edits: [ExpansionEdit] = []
  for (index, (edit, node)) in changes.enumerated() {
    let root = node.root
    let text = Array(root.description.utf8)
    let start = edit.range.lowerBound.utf8Offset - root.position.utf8Offset
    let end = edit.range.upperBound.utf8Offset - root.position.utf8Offset
    guard 0 <= start, start <= end, end <= text.count else {
      return nil
    }
    let old = text[start..<end]
    let new = Array(edit.replacement.utf8)
    let (prefix, suffix) = commonAffixLengths(Array(old), new)
    guard prefix + suffix < max(old.count, new.count) else {
      continue
    }
    var original = Array(old.dropFirst(prefix).dropLast(suffix))
    var replacement = Array(new.dropFirst(prefix).dropLast(suffix))
    let rewrittenStart = offset(edit.range.lowerBound.advanced(by: prefix), node)
    if original.isEmpty {
      // An insertion has no text that `fix` can check in the file, so it also replaces the bytes after
      // it with themselves, up to a character boundary and not into another change of the Fix-It
      // or across a rewritten attribute prefix.
      let insertion = start + prefix
      let nextChange = changes.enumerated().filter { $0.offset != index && $0.element.node.root.id == root.id }
        .map { $0.element.edit.range.lowerBound.utf8Offset - root.position.utf8Offset }
        .filter { $0 >= insertion }.min()
      let nextDeletion = sourceMap.nextDeletionOffset(strictlyAfter: rewrittenStart).map {
        insertion + ($0 - rewrittenStart)
      }
      var contextEnd = min(
        insertion + insertionContextLength,
        text.count,
        nextChange ?? text.count,
        nextDeletion ?? text.count
      )
      while contextEnd > insertion && contextEnd < text.count && text[contextEnd] & 0xC0 == 0x80 {
        contextEnd -= 1
      }
      original = Array(text[insertion..<contextEnd])
      replacement += original
      edits.append(
        ExpansionEdit(
          offset: sourceMap.originalOffsetAfter(rewrittenStart),
          original: String(decoding: original, as: UTF8.self),
          replacement: String(decoding: replacement, as: UTF8.self)
        )
      )
    } else {
      let rewrittenEnd = rewrittenStart + original.count
      let mappedOriginal = sourceMap.restoringDeletions(in: original, range: rewrittenStart..<rewrittenEnd)
      edits.append(
        ExpansionEdit(
          offset: sourceMap.originalOffsetAfter(rewrittenStart),
          original: String(decoding: mappedOriginal, as: UTF8.self),
          replacement: String(decoding: replacement, as: UTF8.self)
        )
      )
    }
  }
  return edits
}

/// The number of bytes after an insertion that its edit also replaces with themselves.
private let insertionContextLength = 8

/// The node in the tree that `change` edits.
private func changedNode(_ change: FixIt.Change) -> Syntax {
  switch change {
  case .replace(let oldNode, _):
    oldNode
  case .replaceLeadingTrivia(let token, _), .replaceTrailingTrivia(let token, _):
    Syntax(token)
  case .replaceChild(let data):
    Syntax(data.parent)
  case .replaceText(_, _, let node):
    node
  }
}

/// The lengths of the longest common prefix and suffix of `old` and `new` that don't overlap, at
/// character boundaries, so the bytes between them are valid UTF-8 on both sides.
private func commonAffixLengths(_ old: [UInt8], _ new: [UInt8]) -> (prefix: Int, suffix: Int) {
  let isContinuation = { (bytes: [UInt8], index: Int) in index < bytes.count && bytes[index] & 0xC0 == 0x80 }
  let shorter = min(old.count, new.count)
  var prefix = 0
  while prefix < shorter && old[prefix] == new[prefix] {
    prefix += 1
  }
  while prefix > 0 && (isContinuation(old, prefix) || isContinuation(new, prefix)) {
    prefix -= 1
  }
  var suffix = 0
  while suffix < shorter - prefix && old[old.count - 1 - suffix] == new[new.count - 1 - suffix] {
    suffix += 1
  }
  while suffix > 0 && (isContinuation(old, old.count - suffix) || isContinuation(new, new.count - suffix)) {
    suffix -= 1
  }
  return (prefix, suffix)
}

private func severity(_ severity: DiagnosticSeverity) -> ExpansionDiagnostic.Severity {
  switch severity {
  case .error: .error
  case .warning: .warning
  case .note: .note
  case .remark: .remark
  }
}

// MARK: - Diagnostic locations

/// Maps a position in a declaration that a macro got to the same position in the original file.
///
/// The macro system detaches the declaration that it passes to an attached macro and maps positions
/// in it back to the declaration it detached it from. But a peer macro gets the declaration with the
/// attributes that the member attribute macros of its type added, for example the `@JavaScriptActor`
/// that `@ExpoModule` adds to a `@JS` function, and that declaration isn't in the original file. So
/// every position after the added attributes is off by their length. A diagnostic in a parameter
/// type of a `@JS` function would be on the next line.
///
/// The start of the declaration is before the added attributes, so the macro system maps it to the
/// start of the original declaration. The text from the keyword of the declaration (`func`, `var`,
/// `init`) to its end is the same in both, so this moves the position by the offset of the keyword
/// in the original declaration. A position before the keyword, in the attributes or the modifiers,
/// isn't mapped.
///
/// An accessor macro can get a declaration that swift-syntax rewrote rather than detached, for
/// example an `@Event` property with a closure in its initializer, and its start doesn't map to the
/// file. Such a declaration is found by its text when no other declaration in the file has it.
private final class OriginalDeclarations {
  /// The declarations in the original file by the UTF-8 offset of their start, with their leading
  /// trivia: the text from the keyword to the end of each, and the position of its keyword.
  private let declarationsByStart: [Int: [(text: String, keyword: AbsolutePosition)]]

  /// The positions of the keywords of the declarations in the original file, by the text from the
  /// keyword to the end of the declaration.
  private let keywordsByText: [String: [AbsolutePosition]]

  /// The positions of the keyword of each declaration that a macro got and of its original
  /// declaration, or `nil` when it has no original declaration.
  private var keywords: [SyntaxIdentifier: (keyword: AbsolutePosition, original: AbsolutePosition)?] = [:]

  init(_ tree: SourceFileSyntax) {
    let collector = DeclarationCollector(viewMode: .sourceAccurate)
    collector.walk(tree)
    var declarationsByStart: [Int: [(text: String, keyword: AbsolutePosition)]] = [:]
    var keywordsByText: [String: [AbsolutePosition]] = [:]
    for declaration in collector.declarations {
      guard let keyword = keywordToken(of: declaration) else {
        continue
      }
      let text = textFromKeyword(keyword, of: declaration)
      declarationsByStart[declaration.position.utf8Offset, default: []].append(
        (text, keyword.positionAfterSkippingLeadingTrivia)
      )
      keywordsByText[text, default: []].append(keyword.positionAfterSkippingLeadingTrivia)
    }
    self.declarationsByStart = declarationsByStart
    self.keywordsByText = keywordsByText
  }

  /// The position in the original file of `position` in `node`, or `nil` when `node` is in the
  /// original file, isn't in a declaration that a macro got, is before its keyword, or its original
  /// declaration isn't found.
  ///
  /// `declarationStart` returns the offset that the macro system maps the start of the declaration
  /// to. It is called once for each declaration.
  func position(
    of position: AbsolutePosition,
    in node: Syntax,
    declarationStart: () -> Int
  ) -> AbsolutePosition? {
    guard !node.root.is(SourceFileSyntax.self), let declaration = node.root.as(DeclSyntax.self) else {
      return nil
    }
    let found: (keyword: AbsolutePosition, original: AbsolutePosition)?
    if let cached = keywords[declaration.id] {
      found = cached
    } else {
      found = keywordToken(of: declaration).flatMap { keyword in
        let text = textFromKeyword(keyword, of: declaration)
        let byStart = declarationsByStart[declarationStart()]?.first { $0.text == text }?.keyword
        let byText = keywordsByText[text].flatMap { $0.count == 1 ? $0.first : nil }
        return (byStart ?? byText).map { (keyword.positionAfterSkippingLeadingTrivia, $0) }
      }
      keywords[declaration.id] = found
    }
    guard let found, position >= found.keyword else {
      return nil
    }
    return AbsolutePosition(utf8Offset: found.original.utf8Offset + position.utf8Offset - found.keyword.utf8Offset)
  }

  /// The position in the original file of `position` in `declaration`, a declaration in a member that the
  /// macro system rebuilt, or `nil` when `position` is before its keyword, or its original declaration
  /// isn't found.
  ///
  /// The macro system rebuilds the member in the tree of the file, and the text before the member stays
  /// the same, so the start of the declaration is the start of its original declaration. That tells apart
  /// declarations with the same text, such as the same member in two classes. When no declaration starts
  /// there with the same text, the declaration is found by its text when no other declaration in the file
  /// has it.
  func position(of position: AbsolutePosition, inDeclaration declaration: DeclSyntax) -> AbsolutePosition? {
    guard let keyword = keywordToken(of: declaration) else {
      return nil
    }
    let keywordPosition = keyword.positionAfterSkippingLeadingTrivia
    guard position >= keywordPosition else {
      return nil
    }
    let text = textFromKeyword(keyword, of: declaration)
    let byStart = declarationsByStart[declaration.position.utf8Offset]?.first { $0.text == text }?.keyword
    let byText = keywordsByText[text].flatMap { $0.count == 1 ? $0.first : nil }
    guard let original = byStart ?? byText else {
      return nil
    }
    return AbsolutePosition(utf8Offset: original.utf8Offset + position.utf8Offset - keywordPosition.utf8Offset)
  }
}

/// Maps a position in a freestanding macro expansion, such as `#script(...)`, in a member that the macro
/// system rebuilt to the same position in the original file.
///
/// When a member attribute macro adds an attribute to a member, the macro system rebuilds the member and
/// expands the freestanding macros in its body in the rebuilt member, which isn't in the original file.
/// It maps a position in the detached macro node only to the rebuilt member, so
/// `BasicMacroExpansionContext.location(of:at:filePathMode:)` returns `nil` for it. `expand` records the
/// node of each freestanding macro that the macro system expands in a rebuilt member. This finds the
/// recorded node that the detached node came from, by its text and by the offset in the rebuilt tree
/// that the macro system maps the position to. Then it maps the position through the innermost
/// declaration around the node whose original declaration `OriginalDeclarations` finds.
private struct RebuiltMacroExpansions {
  /// The freestanding macro nodes in rebuilt members, before the macro system detached them.
  let nodes: [Syntax]
  let originalDeclarations: OriginalDeclarations

  /// The position in the original file of `position` in `node`, or `nil` when the root of `node` isn't a
  /// freestanding macro expansion from a rebuilt member, or the original declaration isn't found.
  /// `mappedOffset` is the offset in the rebuilt member that the macro system maps the position to.
  func position(of position: AbsolutePosition, in node: Syntax, mappedOffset: Int) -> AbsolutePosition? {
    let detached = node.root
    guard detached.asProtocol(FreestandingMacroExpansionSyntax.self) != nil else {
      return nil
    }
    let offsetInExpansion = position.utf8Offset - detached.position.utf8Offset
    let text = detached.description
    let source = nodes.first { candidate in
      candidate.description == text
        && candidate.position.utf8Offset - candidate.root.position.utf8Offset + offsetInExpansion == mappedOffset
    }
    guard let source else {
      return nil
    }
    // The rebuilt member differs from the original only in the attributes before its keyword, so each
    // declaration in it has the same text from its keyword as in the original file.
    let positionInRoot = AbsolutePosition(utf8Offset: source.position.utf8Offset + offsetInExpansion)
    var ancestor = source.parent
    while let current = ancestor {
      if let declaration = current.as(DeclSyntax.self),
        let original = originalDeclarations.position(of: positionInRoot, inDeclaration: declaration)
      {
        return original
      }
      ancestor = current.parent
    }
    return nil
  }
}

/// The first token of `declaration` after its attributes and modifiers, such as `func` or `var`.
private func keywordToken(of declaration: DeclSyntax) -> TokenSyntax? {
  for child in declaration.children(viewMode: .sourceAccurate)
  where !child.is(AttributeListSyntax.self) && !child.is(DeclModifierListSyntax.self) {
    if let token = child.firstToken(viewMode: .sourceAccurate) {
      return token
    }
  }
  return nil
}

/// The source text of `declaration` from `keyword` to its end, without the trailing trivia.
private func textFromKeyword(_ keyword: TokenSyntax, of declaration: DeclSyntax) -> String {
  let text = Array(declaration.description.utf8)
  let start = keyword.positionAfterSkippingLeadingTrivia.utf8Offset - declaration.position.utf8Offset
  let end = declaration.endPositionBeforeTrailingTrivia.utf8Offset - declaration.position.utf8Offset
  return String(decoding: text[start..<end], as: UTF8.self)
}

/// Collects every declaration in a tree.
private final class DeclarationCollector: SyntaxAnyVisitor {
  private(set) var declarations: [DeclSyntax] = []

  override func visitAny(_ node: Syntax) -> SyntaxVisitorContinueKind {
    if let declaration = node.as(DeclSyntax.self) {
      declarations.append(declaration)
    }
    return .visitChildren
  }
}

// MARK: - Symbols

/// A declaration that `--symbol` can name.
private struct SymbolDeclaration {
  enum Kind {
    case type
    case `extension`
    case member
  }

  /// The names from the outermost type to the declaration, joined with dots: `MyModule.greet`. An
  /// extension has the path of the type it extends.
  let path: String
  let kind: Kind
  let node: Syntax

  /// For a member, the type or extension that declares it.
  let parent: Syntax?
}

/// Collects the types, extensions and members in a tree, also those inside `#if` blocks. Function
/// bodies are skipped, so a local type isn't a symbol.
private final class SymbolIndex: SyntaxVisitor {
  private(set) var declarations: [SymbolDeclaration] = []
  private var scopes: [(path: String, node: Syntax)] = []

  init(_ tree: some SyntaxProtocol) {
    super.init(viewMode: .sourceAccurate)
    walk(tree)
  }

  override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
    enterType(node, name: node.name)
  }

  override func visitPost(_ node: ClassDeclSyntax) {
    scopes.removeLast()
  }

  override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
    enterType(node, name: node.name)
  }

  override func visitPost(_ node: StructDeclSyntax) {
    scopes.removeLast()
  }

  override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
    enterType(node, name: node.name)
  }

  override func visitPost(_ node: EnumDeclSyntax) {
    scopes.removeLast()
  }

  override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
    enterType(node, name: node.name)
  }

  override func visitPost(_ node: ActorDeclSyntax) {
    scopes.removeLast()
  }

  override func visit(_ node: ProtocolDeclSyntax) -> SyntaxVisitorContinueKind {
    enterType(node, name: node.name)
  }

  override func visitPost(_ node: ProtocolDeclSyntax) {
    scopes.removeLast()
  }

  override func visit(_ node: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind {
    let path = qualified(symbolTypePath(of: node.extendedType))
    declarations.append(SymbolDeclaration(path: path, kind: .extension, node: Syntax(node), parent: nil))
    scopes.append((path, Syntax(node)))
    return .visitChildren
  }

  override func visitPost(_ node: ExtensionDeclSyntax) {
    scopes.removeLast()
  }

  override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
    addMember(node, names: [node.name.text])
  }

  override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
    addMember(
      node,
      names: node.bindings.compactMap { $0.pattern.as(IdentifierPatternSyntax.self)?.identifier.text }
    )
  }

  override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind {
    addMember(node, names: ["init"])
  }

  override func visit(_ node: SubscriptDeclSyntax) -> SyntaxVisitorContinueKind {
    addMember(node, names: ["subscript"])
  }

  override func visit(_ node: EnumCaseDeclSyntax) -> SyntaxVisitorContinueKind {
    addMember(node, names: node.elements.map(\.name.text))
  }

  private func enterType(_ node: some DeclSyntaxProtocol, name: TokenSyntax) -> SyntaxVisitorContinueKind {
    let path = qualified(name.text)
    declarations.append(SymbolDeclaration(path: path, kind: .type, node: Syntax(node), parent: nil))
    scopes.append((path, Syntax(node)))
    return .visitChildren
  }

  /// Records a member of the innermost type. Doesn't visit the children: a declaration in a body or
  /// an accessor isn't a member.
  private func addMember(_ node: some DeclSyntaxProtocol, names: [String]) -> SyntaxVisitorContinueKind {
    if let scope = scopes.last {
      for name in names.map(withoutBackticks) {
        declarations.append(
          SymbolDeclaration(path: "\(scope.path).\(name)", kind: .member, node: Syntax(node), parent: scope.node)
        )
      }
    }
    return .skipChildren
  }

  /// `name` inside the innermost type, without backticks: `` `default` `` is `default`.
  private func qualified(_ name: String) -> String {
    let name = withoutBackticks(name)
    return scopes.last.map { "\($0.path).\(name)" } ?? name
  }
}

/// Removes from the member blocks of `parents` every member that isn't in `kept`, except the type
/// aliases. An `#if` block stays with the kept members inside it.
private final class MemberPruner: SyntaxRewriter {
  private let parents: Set<SyntaxIdentifier>
  private let kept: Set<SyntaxIdentifier>

  init(parents: Set<SyntaxIdentifier>, kept: Set<SyntaxIdentifier>) {
    self.parents = parents
    self.kept = kept
    super.init(viewMode: .sourceAccurate)
  }

  override func visit(_ node: MemberBlockSyntax) -> MemberBlockSyntax {
    guard let parent = node.parent, parents.contains(parent.id) else {
      return super.visit(node)
    }
    return node.with(\.members, prune(node.members))
  }

  private func prune(_ members: MemberBlockItemListSyntax) -> MemberBlockItemListSyntax {
    MemberBlockItemListSyntax(
      members.compactMap { item -> MemberBlockItemSyntax? in
        // The macros resolve the type aliases of the type in the types of its members.
        if kept.contains(item.decl.id) || item.decl.is(TypeAliasDeclSyntax.self) {
          return item
        }
        guard let ifConfig = item.decl.as(IfConfigDeclSyntax.self) else {
          return nil
        }
        let clauses = ifConfig.clauses.map { clause -> IfConfigClauseSyntax in
          guard case .decls(let decls) = clause.elements else {
            return clause
          }
          return clause.with(\.elements, .decls(prune(decls)))
        }
        let keepsMember = clauses.contains { clause in
          guard case .decls(let decls) = clause.elements else {
            return false
          }
          // A clause with only type aliases left keeps no member.
          return decls.contains { !$0.decl.is(TypeAliasDeclSyntax.self) }
        }
        return keepsMember
          ? item.with(\.decl, DeclSyntax(ifConfig.with(\.clauses, IfConfigClauseListSyntax(clauses)))) : nil
      }
    )
  }
}
