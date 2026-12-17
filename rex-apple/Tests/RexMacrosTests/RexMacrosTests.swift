import ExpoModulesMacrosCore
import Foundation
import RexMacrosCore
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacrosGenericTestSupport
import Testing

/// A Spec as `rex-codegen` writes it, and the class that implements it.
private let clipboardSpec = """
  @RexSpec(
    name: "Clipboard",
    implementation: Clipboard.self,
    fingerprints: ["add": "00000000000000a1", "echo": "00000000000000a2", "pick": "00000000000000a3", "ready": "00000000000000a4", "title": "00000000000000a5", "set:title": "00000000000000a5", "peek": "00000000000000a6", "map": "00000000000000a7", "secret": "00000000000000a8", "changed": "00000000000000b1", "cleared": "00000000000000b2"],
    events: ["changed", "cleared"],
    observed: ["changed"],
    rs: ["secret"]
  )
  nonisolated public protocol ClipboardSpec: RexModuleSpec {
    func add(a: Int, b: Int) throws -> Int
    func echo(text: String) throws -> String
    func pick(delay: Int) async throws -> String
    var ready: Bool { get }
    var title: String { get set }
    @MainActor func peek(prefix: String) throws -> String
    func map(items: [String], transform: @escaping @Sendable (String) throws -> String) throws -> [String]
    func secret() throws -> Int
    func changed(_ payload: ClipboardChange)
    func changedObserved()
    func changedUnobserved()
    func cleared()
  }
  """

private let clipboardClass = """
  @RexModule
  public final class Clipboard: ClipboardSpec {
    public func add(a: Int, b: Int) -> Int { a + b }
  }
  """

/// What a test reads when it fails: the whole expansion.
private func dump(_ expansion: Expansion) -> Comment {
  Comment(rawValue: expansion.source + "\n" + expansion.diagnostics.joined(separator: "\n"))
}

@Suite("@RexSpec")
struct RexSpecTests {
  @Test
  func `The Rust half: a vtable entry per member, by name and fingerprint, with the member's convention`() {
    let rex = expand(clipboardSpec, specs: rexOnlySpecs)
    #expect(rex.diagnostics.isEmpty, dump(rex))
    for entry in [
      #".function("add", 0x00000000000000a1, 0, "#,
      #".function("echo", 0x00000000000000a2, 1, "#,
      #".function("pick", 0x00000000000000a3, 2, "#,
      #".getter("ready", 0x00000000000000a4, 0, "#,
      #".getter("title", 0x00000000000000a5, 1, "#,
      #".setter("title", 0x00000000000000a5, 1, "#,
      #".function("peek", 0x00000000000000a6, 257, "#,
      #".function("map", 0x00000000000000a7, 1, "#,
      #".function("secret", 0x00000000000000a8, 0, "#,
      #".event("changed", 0x00000000000000b1"#,
      #".event("cleared", 0x00000000000000b2"#,
    ] {
      #expect(rex.source.contains(entry), Comment(rawValue: entry + "\n" + dump(rex).rawValue))
    }
    // The direct convention: the instance, the arguments as they are, and the error out-parameter last.
    #expect(rex.source.contains("_rexDirect(e) {"), dump(rex))
    #expect(rex.source.contains("as @convention(c) (UnsafeRawPointer, Int, Int, UnsafeMutablePointer<rex_buf>) -> Int"), dump(rex))
    // Each thunk names the implementation, so the call is direct (no existential).
    #expect(rex.source.contains("_rexSelf(s, as: Clipboard.self)"), dump(rex))
    #expect(rex.source.contains("_rexInstancePointer(Clipboard.self)"), dump(rex))
    // A sync `@MainActor` member runs through `_rexOnMain`, which checks the thread.
    #expect(rex.source.contains(#"_rexOnMain("Clipboard.peek")"#), dump(rex))
  }

  @Test
  func `Events become emit functions, and observed events get empty hooks and the listening switch`() {
    let rex = expand(clipboardSpec, specs: rexOnlySpecs)
    #expect(rex.source.contains("_rexEvents._emit(\"changed\", payload)"), dump(rex))
    #expect(rex.source.contains("_rexEvents._emit(\"cleared\")"), dump(rex))
    #expect(rex.source.contains("func changedObserved() {\n"), dump(rex))
    #expect(rex.source.contains("func changedUnobserved() {\n"), dump(rex))
    #expect(rex.source.contains("case \"changed\":"), dump(rex))
    #expect(!rex.source.contains("func clearedObserved()"), dump(rex))
  }

  @Test
  func `The JavaScript half is Expo's expansion of the requirements, without Rust-only members and events`() {
    let rex = expand(clipboardSpec, specs: rexExpoSpecs)
    #expect(rex.diagnostics.isEmpty, dump(rex))
    #expect(rex.source.contains("func _rexDecorateSpec(object: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws"), dump(rex))
    #expect(rex.source.contains(#""add""#), dump(rex))
    #expect(rex.source.contains(#""pick""#), dump(rex))
    #expect(!rex.source.contains("_decorateModule("), dump(rex))
    // Rust-only members stay out of JavaScript; the vtable still has them.
    let javaScriptHalf = rex.source.components(separatedBy: "_rexDecorateSpec").dropFirst().joined()
    #expect(!javaScriptHalf.contains(#""secret""#), dump(rex))
    #expect(rex.source.contains(#".function("secret""#), dump(rex))
    // An event reaches JavaScript and Rust.
    #expect(rex.source.contains("_rexEvents._emit(\"changed\", payload)"), dump(rex))
  }

  @Test
  func `The JavaScript half matches Expo's expansion of the same members on an @ExpoModule class`() {
    let spec = """
      @RexSpec(name: "Counter", implementation: Counter.self, fingerprints: ["add": "0000000000000001", "label": "0000000000000002"], events: [], observed: [], rs: [])
      public protocol CounterSpec: RexModuleSpec {
        func add(a: Int, b: Int) throws -> Int
        func label(count: Int) async throws -> String
      }
      """
    let expo = """
      @ExpoModule("Counter")
      public final class Counter {
        @JS func add(a: Int, b: Int) throws -> Int { fatalError() }
        @JS func label(count: Int) async throws -> String { fatalError() }
      }
      """
    let rex = expand(spec, specs: rexExpoSpecs)
    let reference = expand(expo, specs: expoSpecs)
    #expect(rex.diagnostics.isEmpty, dump(rex))
    let body = { (source: String, name: String) -> String in
      guard let start = source.range(of: "func \(name)(object: borrowing JavaScriptObject") else { return "" }
      let rest = source[start.upperBound...]
      guard let open = rest.firstIndex(of: "{") else { return "" }
      var depth = 0
      var index = open
      while index < rest.endIndex {
        if rest[index] == "{" { depth += 1 }
        if rest[index] == "}" {
          depth -= 1
          if depth == 0 { return String(rest[open...index]) }
        }
        index = rest.index(after: index)
      }
      return ""
    }
    let rexBody = body(rex.source, "_rexDecorateSpec")
    #expect(!rexBody.isEmpty, dump(rex))
    #expect(rexBody == body(reference.source, "_decorateModule"), dump(rex))
  }

  @Test
  func `Installed closures synthesize accessors and installer on the Spec extension, staying out of JavaScript`() {
    let spec = """
      @RexSpec(
        name: "Frame",
        implementation: FrameModule.self,
        fingerprints: ["ping": "00000000000000c0", "installProfiles": "00000000000000c1", "installDecider": "00000000000000c2"],
        events: [],
        observed: [],
        rs: ["installProfiles", "installDecider"],
        installed: ["profiles", "decider"]
      )
      nonisolated public protocol FrameSpec: RexModuleSpec {
        func ping() throws -> Int
        var profiles: FrameProfiles { get throws }
        var profilesOrNull: FrameProfiles? { get }
        func installProfiles(create: @escaping @Sendable (String) throws -> Bool, release: @escaping @Sendable (Int64) throws -> Void) throws
        var decider: @Sendable (Int32) throws -> Int32 { get throws }
        var deciderOrNull: (@Sendable (Int32) throws -> Int32)? { get }
        func installDecider(run: @escaping @Sendable (Int32) throws -> Int32) throws
      }
      """
    let rex = expand(spec, specs: rexExpoSpecs)
    #expect(rex.diagnostics.isEmpty, dump(rex))
    // Vtable has the installer functions and none of the accessors.
    #expect(rex.source.contains(#".function("installProfiles", 0x00000000000000c1"#), dump(rex))
    #expect(rex.source.contains(#".function("installDecider", 0x00000000000000c2"#), dump(rex))
    #expect(!rex.source.contains(#".getter("profiles""#), dump(rex))
    #expect(!rex.source.contains(#".getter("profilesOrNull""#), dump(rex))
    #expect(!rex.source.contains(#".getter("decider""#), dump(rex))
    // Extension synthesizes both multi-closure holder and single-closure accessors.
    #expect(rex.source.contains(#"try _rexInstalled.require(0, member: "profiles", as: (FrameProfiles).self)"#), dump(rex))
    #expect(rex.source.contains("_rexInstalled.get(0, as: (FrameProfiles).self)"), dump(rex))
    #expect(rex.source.contains("_rexInstalled.set(0, FrameProfiles(create: create, release: release))"), dump(rex))
    #expect(rex.source.contains(#"try _rexInstalled.require(1, member: "decider", as: _rexSpec_FrameSpec.Slot1.self).value"#), dump(rex))
    #expect(rex.source.contains("_rexInstalled.set(1, _rexSpec_FrameSpec.Slot1(value: run))"), dump(rex))
    // JavaScript and Node halves include `ping` and omit installed closures completely.
    let decorateStart = rex.source.range(of: "func _rexDecorateSpec")
    #expect(decorateStart != nil, dump(rex))
    if let decorateStart {
      let decorateTail = String(rex.source[decorateStart.lowerBound...])
      let decorateEnd = decorateTail.range(of: "\n  }")?.upperBound ?? decorateTail.endIndex
      let javaScriptHalf = String(decorateTail[..<decorateEnd])
      #expect(javaScriptHalf.contains(#""ping""#), dump(rex))
      #expect(!javaScriptHalf.contains("installProfiles"), dump(rex))
      #expect(!javaScriptHalf.contains("profiles"), dump(rex))
    }
    let node = expand(spec, specs: rexNodeSpecs)
    #expect(node.diagnostics.isEmpty, dump(node))
    let nodeHalf = node.source.components(separatedBy: "#if REX_NODE").dropFirst().first?.components(separatedBy: "#endif").first ?? ""
    #expect(nodeHalf.contains(#".function("ping""#), dump(node))
    #expect(!nodeHalf.contains("installProfiles"), dump(node))
    #expect(!nodeHalf.contains("installDecider"), dump(node))
  }

  @Test
  func `A Spec with no implementation argument is refused`() {
    let rex = expand(
      """
      @RexSpec(name: "Counter", fingerprints: [:], events: [], observed: [], rs: [])
      public protocol CounterSpec: RexModuleSpec {
        func add(a: Int, b: Int) throws -> Int
      }
      """,
      specs: rexOnlySpecs
    )
    #expect(!rex.diagnostics.isEmpty, dump(rex))
  }
}

@Suite("@RexModule")
struct RexModuleTests {
  @Test
  func `@RexModule registers the class and exports its vtable`() {
    let rex = expand(clipboardClass, specs: rexOnlySpecs)
    #expect(rex.diagnostics.isEmpty, dump(rex))
    #expect(rex.source.contains("@c(rex_apple_Clipboard_vtable)"), dump(rex))
    #expect(rex.source.contains("return Clipboard._rexVTable.pointer"), dump(rex))
    #expect(rex.source.contains("nonisolated public let _rexEvents = RexEventDispatcher(module: Clipboard._rexName)"), dump(rex))
    #expect(rex.source.contains("nonisolated public static func _rexCreate() -> any RexModule"), dump(rex))
  }

  @Test
  func `With Expo, @RexModule is Expo's module and decorates it with the Spec's JavaScript half`() {
    let rex = expand(
      """
      @RexModule
      public final class Clipboard: ClipboardSpec {
        public func add(a: Int, b: Int) -> Int { a + b }
        @JS func describe(value: JavaScriptValue) -> String { "" }
      }
      """,
      specs: rexExpoSpecs
    )
    #expect(rex.diagnostics.isEmpty, dump(rex))
    #expect(rex.source.contains("try _rexDecorateSpec(object: object, in: runtime)"), dump(rex))
    #expect(rex.source.contains(#""describe""#), dump(rex))
    #expect(rex.source.contains("nonisolated public static var _jsName: String {\n    _rexName\n  }"), dump(rex))
  }

  @Test
  func `A class with no Spec is refused`() {
    for specs in [rexOnlySpecs, rexExpoSpecs] {
      let rex = expand("@RexModule\npublic final class Clipboard {\n  public func add(a: Int, b: Int) -> Int { a + b }\n}", specs: specs)
      #expect(rex.diagnostics.contains { $0.contains("error") && $0.contains("Spec") }, dump(rex))
    }
  }

  @Test
  func `A hand-written @Rex member says to declare it in Rust`() {
    let rex = expand(
      """
      @RexModule
      public final class Clipboard: ClipboardSpec {
        @Rex func add(a: Int, b: Int) -> Int { a + b }
      }
      """,
      specs: rexOnlySpecs
    )
    #expect(rex.diagnostics.contains { $0.contains("error") && $0.contains("Rust") }, dump(rex))
  }

  @Test
  func `An @Event property is refused: events are declared in Rust`() {
    let rex = expand(
      """
      @RexModule
      public final class Clipboard: ClipboardSpec {
        @Event var changed: (Int) -> Void
      }
      """,
      specs: rexOnlySpecs
    )
    #expect(rex.diagnostics.contains { $0.contains("error") && $0.contains("Rust") }, dump(rex))
  }
}
