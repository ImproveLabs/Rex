import SwiftDiagnostics
import SwiftIfConfig
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacros

/// The source of a `@RexcModule` class as Expo's macro code must see it: `@RexcModule` spelled
/// `@ExpoModule`, each `@Rexc` spelled `@JS`, and (for the Expo build) the members of a
/// `#if canImport(ExpoModulesCore)` block lifted out of it, since that block is active wherever the
/// Expo half compiles. Rexc runs Expo's own macro implementations on this rewritten class, so the
/// JavaScript half is Expo's code, not a copy of it.
///
/// The rewrite is textual and records each edit, so a node of the rewritten class maps back to the
/// node at the same place in the original source (see `RexcMappedContext`), and Expo's diagnostics
/// and Fix-Its land on the user's code.
public struct RexcRewrite {
  struct Edit {
    /// UTF-8 offset in the original text of the declaration.
    let start: Int
    let length: Int
    let replacement: String
  }

  public let original: Syntax
  public let rewritten: Syntax
  let edits: [Edit]

  /// Rewrites a `@RexcModule` class. `forExpo` lifts the `#if canImport(ExpoModulesCore)` members.
  public static func module(_ classDecl: ClassDeclSyntax, forExpo: Bool) -> RexcRewrite {
    var edits: [Edit] = []
    let base = classDecl.position.utf8Offset
    for attribute in classDecl.attributes {
      if let attribute = attribute.as(AttributeSyntax.self), attribute.attributeName.trimmedDescription == "RexcModule" {
        let token = attribute.attributeName
        edits.append(Edit(start: token.positionAfterSkippingLeadingTrivia.utf8Offset - base, length: "RexcModule".utf8.count, replacement: "ExpoModule"))
      }
    }
    collectMemberEdits(classDecl.memberBlock.members, base: base, forExpo: forExpo, into: &edits)
    return RexcRewrite(original: Syntax(classDecl), edits: edits) {
      Syntax(Parser.parse(source: $0).statements.first!.item.as(DeclSyntax.self)!.as(ClassDeclSyntax.self)!)
    }
  }

  /// Rewrites a Spec protocol as the `@ExpoModule` class whose `@JS` members are its requirements, for Expo's macro
  /// code to bind: `@RexcSpec(…)` becomes `@ExpoModule("<name>")`, `protocol` becomes `final class` without the
  /// refined protocols, each requirement JavaScript calls gets `@JS` and a body, a sync `@MainActor` one is `async`
  /// to Expo (as Rexc's sync main-actor members are: DESIGN.md, "Apple: main-actor members"), and the events, their
  /// hooks and the `rs` members are left out.
  public static func spec(_ protocolDecl: ProtocolDeclSyntax, model: RexcModuleModel) -> RexcRewrite {
    var edits: [Edit] = []
    let base = protocolDecl.position.utf8Offset
    func replace(_ node: some SyntaxProtocol, with text: String) {
      let start = node.positionAfterSkippingLeadingTrivia.utf8Offset
      edits.append(Edit(start: start - base, length: node.endPositionBeforeTrailingTrivia.utf8Offset - start, replacement: text))
    }
    func insert(_ text: String, at position: AbsolutePosition) {
      edits.append(Edit(start: position.utf8Offset - base, length: 0, replacement: text))
    }
    if let attribute = attribute(named: "RexcSpec", of: protocolDecl) {
      replace(attribute, with: "@ExpoModule(\(StringLiteralExprSyntax(content: model.name).description))")
    }
    replace(protocolDecl.protocolKeyword, with: "final class")
    if let inheritance = protocolDecl.inheritanceClause {
      replace(inheritance, with: "")
    }
    let javaScript = Set(model.members.filter { !$0.rs }.map(\.name))
    for item in protocolDecl.memberBlock.members {
      let decl = item.decl
      guard let name = memberName(decl), javaScript.contains(name) else {
        replace(item, with: "")
        continue
      }
      insert("@JS ", at: decl.positionAfterSkippingLeadingTrivia)
      if let function = decl.as(FunctionDeclSyntax.self) {
        if function.signature.effectSpecifiers?.asyncSpecifier == nil, attribute(named: "MainActor", of: function) != nil {
          insert(" async", at: function.signature.parameterClause.endPositionBeforeTrailingTrivia)
        }
        insert(" { fatalError() }", at: function.endPositionBeforeTrailingTrivia)
      } else if let variable = decl.as(VariableDeclSyntax.self) {
        for binding in variable.bindings {
          guard let accessors = binding.accessorBlock else { continue }
          replace(accessors, with: hasSetter(binding) ? "{ get { fatalError() } set { fatalError() } }" : "{ fatalError() }")
        }
      }
    }
    return RexcRewrite(original: Syntax(protocolDecl), edits: edits) {
      Syntax(Parser.parse(source: $0).statements.first!.item.as(DeclSyntax.self)!.as(ClassDeclSyntax.self)!)
    }
  }

  /// Rewrites a type declaration, renaming its own attributes (for example `RexcRecord` to `Record`).
  public static func type(_ decl: some DeclGroupSyntax, renaming names: [String: String]) -> RexcRewrite {
    var edits: [Edit] = []
    let base = decl.position.utf8Offset
    for element in decl.attributes {
      guard let attribute = element.as(AttributeSyntax.self), let newName = names[attribute.attributeName.trimmedDescription] else {
        continue
      }
      let token = attribute.attributeName
      edits.append(Edit(start: token.positionAfterSkippingLeadingTrivia.utf8Offset - base, length: token.trimmedLength.utf8Length, replacement: newName))
    }
    return RexcRewrite(original: Syntax(decl), edits: edits) {
      Syntax(Parser.parse(source: $0).statements.first!.item.as(DeclSyntax.self)!)
    }
  }

  /// Rewrites a single member, spelling `@Rexc` as `@JS`.
  public static func member(_ decl: some DeclSyntaxProtocol) -> RexcRewrite {
    var edits: [Edit] = []
    let base = decl.position.utf8Offset
    renameRexcAttribute(of: Syntax(decl), base: base, into: &edits)
    return RexcRewrite(original: Syntax(decl), edits: edits) {
      // No line break after the brace: the member's own leading trivia starts it, so offsets match.
      Syntax(Parser.parse(source: "class _RexcMember {\($0)\n}").statements.first!.item.as(ClassDeclSyntax.self)!
        .memberBlock.members.first!.decl)
    }
  }

  private init(original: Syntax, edits: [Edit], parse: (String) -> Syntax) {
    self.original = original
    self.edits = edits.sorted { $0.start < $1.start }
    var text = Array(original.description.utf8)
    for edit in self.edits.reversed() {
      text.replaceSubrange(edit.start..<(edit.start + edit.length), with: Array(edit.replacement.utf8))
    }
    self.rewritten = parse(String(decoding: text, as: UTF8.self))
  }

  /// The original offset (relative to the declaration) of an offset in the rewritten text.
  func originalOffset(of rewrittenOffset: Int) -> Int {
    var delta = 0
    for edit in edits {
      let newStart = edit.start + delta
      if rewrittenOffset < newStart {
        break
      }
      let newEnd = newStart + edit.replacement.utf8.count
      if rewrittenOffset < newEnd {
        // Inside a replaced range: the start of the original range.
        return edit.start
      }
      delta += edit.replacement.utf8.count - edit.length
    }
    return rewrittenOffset - delta
  }

  /// The node of the original source at the place of `node` of the rewritten source: the outermost
  /// node of the same kind that starts there, or the token there.
  public func originalNode(for node: Syntax) -> Syntax {
    guard node.root == rewritten.root else {
      return node
    }
    let rewrittenOffset = node.positionAfterSkippingLeadingTrivia.utf8Offset - rewritten.position.utf8Offset
    let offset = original.position.utf8Offset + originalOffset(of: rewrittenOffset)
    guard let token = original.token(at: AbsolutePosition(utf8Offset: offset)) else {
      return original
    }
    var candidate = Syntax(token)
    var best: Syntax?
    while true {
      if candidate.kind == node.kind && candidate.positionAfterSkippingLeadingTrivia.utf8Offset == offset {
        best = candidate
      }
      guard let parent = candidate.parent, parent.positionAfterSkippingLeadingTrivia.utf8Offset == offset else {
        break
      }
      candidate = parent
    }
    return best ?? Syntax(token)
  }


  /// The text that a Fix-It should write in the original source, for `newText` that Expo's code wrote
  /// to replace `node` of the rewritten source: each rewrite inside `node` undone, so a Fix-It that
  /// rewrites the whole class keeps `@RexcModule` and `@Rexc`. Nil when an edit can't be undone in the
  /// new text (a removed `#if` line, or a renamed attribute that the Fix-It changed), and the Fix-It
  /// is dropped rather than applied with Expo's spelling.
  func originalText(of newText: String, replacing node: Syntax) -> String? {
    let start = node.position.utf8Offset - rewritten.position.utf8Offset
    let end = node.endPosition.utf8Offset - rewritten.position.utf8Offset
    let originalSource = Array(original.description.utf8)
    var delta = 0
    var result = Array(newText.utf8)
    var cursor = 0
    for edit in edits {
      let newStart = edit.start + delta
      delta += edit.replacement.utf8.count - edit.length
      guard newStart >= start, newStart < end else { continue }
      let needle = Array(edit.replacement.utf8)
      guard !needle.isEmpty, let found = firstIndex(of: needle, in: result, from: cursor) else {
        return nil
      }
      let originalSlice = originalSource[edit.start..<(edit.start + edit.length)]
      result.replaceSubrange(found..<(found + needle.count), with: originalSlice)
      cursor = found + originalSlice.count
    }
    return String(decoding: result, as: UTF8.self)
  }

  private func firstIndex(of needle: [UInt8], in haystack: [UInt8], from start: Int) -> Int? {
    guard haystack.count >= needle.count else { return nil }
    var index = start
    while index + needle.count <= haystack.count {
      if haystack[index..<(index + needle.count)].elementsEqual(needle) { return index }
      index += 1
    }
    return nil
  }

  func containsEdits(_ node: Syntax) -> Bool {
    let start = node.position.utf8Offset - rewritten.position.utf8Offset
    let end = node.endPosition.utf8Offset - rewritten.position.utf8Offset
    var delta = 0
    for edit in edits {
      let newStart = edit.start + delta
      delta += edit.replacement.utf8.count - edit.length
      if newStart >= start && newStart < end { return true }
    }
    return false
  }

  /// The node of the rewritten source that corresponds to `node` of the original source.
  public func rewrittenNode<T: SyntaxProtocol>(for node: T, as type: T.Type) -> T? {
    let relative = node.positionAfterSkippingLeadingTrivia.utf8Offset - original.position.utf8Offset
    var delta = 0
    for edit in edits where edit.start + edit.length <= relative {
      delta += edit.replacement.utf8.count - edit.length
    }
    let offset = rewritten.position.utf8Offset + relative + delta
    guard let token = rewritten.token(at: AbsolutePosition(utf8Offset: offset)) else {
      return nil
    }
    var candidate: Syntax? = Syntax(token)
    var found: T?
    while let current = candidate, current.positionAfterSkippingLeadingTrivia.utf8Offset == offset {
      if let match = current.as(T.self) {
        found = match
      }
      candidate = current.parent
    }
    return found
  }

  private static func collectMemberEdits(
    _ members: MemberBlockItemListSyntax,
    base: Int,
    forExpo: Bool,
    into edits: inout [Edit]
  ) {
    for member in members {
      if let ifConfig = member.decl.as(IfConfigDeclSyntax.self), forExpo, isExpoCondition(ifConfig) {
        // `#if canImport(ExpoModulesCore)` is active in the Expo build: keep the members of its first
        // clause, drop the directives and any `#else` clause.
        for (index, clause) in ifConfig.clauses.enumerated() {
          if index == 0 {
            let directiveEnd =
              clause.condition.map { $0.endPositionBeforeTrailingTrivia } ?? clause.poundKeyword.endPositionBeforeTrailingTrivia
            edits.append(
              Edit(
                start: clause.poundKeyword.positionAfterSkippingLeadingTrivia.utf8Offset - base,
                length: directiveEnd.utf8Offset - clause.poundKeyword.positionAfterSkippingLeadingTrivia.utf8Offset,
                replacement: ""
              )
            )
            if case .decls(let nested) = clause.elements {
              collectMemberEdits(nested, base: base, forExpo: forExpo, into: &edits)
            }
          } else {
            edits.append(
              Edit(
                start: clause.positionAfterSkippingLeadingTrivia.utf8Offset - base,
                length: clause.endPositionBeforeTrailingTrivia.utf8Offset - clause.positionAfterSkippingLeadingTrivia.utf8Offset,
                replacement: ""
              )
            )
          }
        }
        let endif = ifConfig.poundEndif
        edits.append(
          Edit(
            start: endif.positionAfterSkippingLeadingTrivia.utf8Offset - base,
            length: endif.trimmedLength.utf8Length,
            replacement: ""
          )
        )
        continue
      }
      renameRexcAttribute(of: Syntax(member.decl), base: base, into: &edits)
    }
  }

  private static func renameRexcAttribute(of decl: Syntax, base: Int, into edits: inout [Edit]) {
    guard let attributes = decl.asProtocol(WithAttributesSyntax.self)?.attributes else {
      return
    }
    for element in attributes {
      guard let attribute = element.as(AttributeSyntax.self), attribute.attributeName.trimmedDescription == "Rexc" else {
        continue
      }
      let token = attribute.attributeName
      edits.append(
        Edit(start: token.positionAfterSkippingLeadingTrivia.utf8Offset - base, length: 3, replacement: "JS")
      )
      // A sync `@MainActor @Rexc` function (which Rexc allows and Expo doesn't) is `async` to Expo: JavaScript calls it
      // from its own thread, so its binding returns a promise and awaits the hop to the main actor, as Expo's binding
      // of an async `@MainActor` function does. Rust and Node still call it in place on the main thread.
      if let function = decl.as(FunctionDeclSyntax.self), function.signature.effectSpecifiers?.asyncSpecifier == nil,
        attributes.contains(where: { $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "MainActor" })
      {
        let end = function.signature.parameterClause.endPositionBeforeTrailingTrivia.utf8Offset
        edits.append(Edit(start: end - base, length: 0, replacement: " async"))
      }
    }
  }
}

/// True for `#if canImport(ExpoModulesCore)`, the block that holds a module's JavaScript-only members.
public func isExpoCondition(_ ifConfig: IfConfigDeclSyntax) -> Bool {
  guard let condition = ifConfig.clauses.first?.condition else {
    return false
  }
  return condition.trimmedDescription.filter { $0 != " " } == "canImport(ExpoModulesCore)"
}

/// A context that hands Expo's macro code the rewritten class and maps everything it reports back to
/// the original source, which is the only tree that the compiler knows.
public final class RexcMappedContext<Base: MacroExpansionContext>: MacroExpansionContext {
  let base: Base
  let rewrites: [RexcRewrite]
  let lexicalContextOverride: [Syntax]?

  public init(base: Base, rewrites: [RexcRewrite], lexicalContext: [Syntax]? = nil) {
    self.base = base
    self.rewrites = rewrites
    self.lexicalContextOverride = lexicalContext
  }

  func map(_ node: Syntax) -> Syntax {
    for rewrite in rewrites where node.root == rewrite.rewritten.root {
      return rewrite.originalNode(for: node)
    }
    return node
  }

  public func makeUniqueName(_ name: String) -> TokenSyntax {
    base.makeUniqueName(name)
  }

  public func diagnose(_ diagnostic: Diagnostic) {
    let fixIts = diagnostic.fixIts.compactMap { fixIt -> FixIt? in
      var undoable = true
      let changes = fixIt.changes.map { change -> FixIt.Change in
          switch change {
          case .replace(let oldNode, let newNode):
            if let rewrite = rewrites.first(where: { oldNode.root == $0.rewritten.root }), rewrite.containsEdits(oldNode) {
              guard let text = rewrite.originalText(of: newNode.description, replacing: oldNode) else {
                undoable = false
                return change
              }
              let target = map(oldNode)
              return .replaceText(range: target.position..<target.endPosition, with: text, in: target)
            }
            return .replace(oldNode: map(oldNode), newNode: newNode)
          case .replaceLeadingTrivia(let token, let newTrivia):
            return .replaceLeadingTrivia(token: map(Syntax(token)).as(TokenSyntax.self) ?? token, newTrivia: newTrivia)
          case .replaceTrailingTrivia(let token, let newTrivia):
            return .replaceTrailingTrivia(token: map(Syntax(token)).as(TokenSyntax.self) ?? token, newTrivia: newTrivia)
          case .replaceText(let range, let with, let source):
            return .replaceText(range: range, with: with, in: map(source))
          default:
            return change
          }
      }
      return undoable ? FixIt(message: fixIt.message, changes: changes) : nil
    }
    base.diagnose(
      Diagnostic(
        node: map(diagnostic.node),
        position: nil,
        message: diagnostic.diagMessage,
        highlights: diagnostic.highlights.map { map($0) },
        notes: diagnostic.notes.map { Note(node: map($0.node), message: $0.noteMessage) },
        fixIts: fixIts
      )
    )
  }

  public func location(
    of node: some SyntaxProtocol,
    at position: PositionInSyntaxNode,
    filePathMode: SourceLocationFilePathMode
  ) -> AbstractSourceLocation? {
    base.location(of: map(Syntax(node)), at: position, filePathMode: filePathMode)
  }

  public var lexicalContext: [Syntax] {
    lexicalContextOverride ?? base.lexicalContext
  }

  public var buildConfiguration: (any BuildConfiguration)? {
    base.buildConfiguration
  }
}

/// The lexical context with `@RexcModule` spelled `@ExpoModule`, for Expo's member macros, which
/// check that they are inside an `@ExpoModule` class.
public func expoLexicalContext(_ context: [Syntax]) -> [Syntax] {
  context.map { node in
    guard let classDecl = node.as(ClassDeclSyntax.self),
      classDecl.attributes.contains(where: { $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "RexcModule" })
    else {
      return node
    }
    let attributes = AttributeListSyntax(
      classDecl.attributes.map { element -> AttributeListSyntax.Element in
        guard let attribute = element.as(AttributeSyntax.self), attribute.attributeName.trimmedDescription == "RexcModule" else {
          return element
        }
        return .attribute(attribute.with(\.attributeName, TypeSyntax(IdentifierTypeSyntax(name: .identifier("ExpoModule")))))
      }
    )
    return Syntax(classDecl.with(\.attributes, attributes))
  }
}
