import ExpoModulesMacrosCore
import Foundation
import RexMacrosCore
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacrosGenericTestSupport
import Testing

private func assertExpansion(
  _ original: String,
  expandedSource expected: String,
  diagnostics: [DiagnosticSpec] = [],
  specs: [String: MacroSpec],
  fixedSource: String? = nil,
  fileID: StaticString = #fileID,
  filePath: StaticString = #filePath,
  line: UInt = #line,
  column: UInt = #column
) {
  assertMacroExpansion(
    original,
    expandedSource: expected,
    diagnostics: diagnostics,
    macroSpecs: specs,
    fixedSource: fixedSource,
    indentationWidth: .spaces(2),
    failureHandler: { failure in
      Issue.record(
        Comment(rawValue: failure.message),
        sourceLocation: Testing.SourceLocation(
          fileID: failure.location.fileID,
          filePath: failure.location.filePath,
          line: failure.location.line,
          column: failure.location.column
        )
      )
    },
    fileID: fileID,
    filePath: filePath,
    line: line,
    column: column
  )
}

/// A module written with `@RexModule`, and the same module written with `@ExpoModule`.
private let rexModule = """
  @RexModule
  public final class Clipboard {
    @Rex nonisolated func read() -> String? { nil }
    @Rex nonisolated func write(text: String) {}
    @Rex nonisolated func pick() async throws -> URL { URL(fileURLWithPath: "/") }
    @Rex nonisolated var ready: Bool { true }
    @Event var changed: (ClipboardChange) -> Void
    @JS func describe(value: JavaScriptValue) -> String { "" }
  }
  """

private let expoModule = """
  @ExpoModule
  public final class Clipboard {
    @JS nonisolated func read() -> String? { nil }
    @JS nonisolated func write(text: String) {}
    @JS nonisolated func pick() async throws -> URL { URL(fileURLWithPath: "/") }
    @JS nonisolated var ready: Bool { true }
    @Event var changed: (ClipboardChange) -> Void
    @JS func describe(value: JavaScriptValue) -> String { "" }
  }
  """

@Suite("@RexModule")
struct RexModuleTests {
  @Test
  func `The JavaScript half of @RexModule and @Rex is Expo's expansion of @ExpoModule and @JS`() {
    let rex = expand(rexModule, specs: rexExpoSpecs)
    let expo = expand(expoModule, specs: expoSpecs)
    #expect(rex.diagnostics == expo.diagnostics)
    #expect(removingRexHalf(rex.source) == normalized(expo.source))
  }

  @Test
  func `Closure parameters and @MainActor members keep Expo's JavaScript expansion`() {
    let body = """
        @MainActor @Rex func title() async -> String { "" }
        @Rex nonisolated func map(_ items: [String], with transform: (String) throws -> String) throws -> [String] { [] }
        @Rex nonisolated func load(_ name: String, with fetch: @Sendable (String) async throws -> String) async throws -> String { "" }
        @Rex nonisolated func count(to limit: Int, report: (Int) -> Void) {}
      }
      """
    let rex = expand("@RexModule\npublic final class Clipboard {\n" + body, specs: rexExpoSpecs)
    let expo = expand(
      "@ExpoModule\npublic final class Clipboard {\n" + body.replacingOccurrences(of: "@Rex", with: "@JS"),
      specs: expoSpecs
    )
    #expect(rex.diagnostics == expo.diagnostics)
    #expect(removingRexHalf(rex.source) == normalized(expo.source))
    // The Rust half: the main-actor member is async for Rust, and each closure is a Rust closure called inline.
    #expect(rex.source.contains("@MainActor title() async->String[async]"))
    // Its task starts on the main actor, with no hop through the global executor first.
    #expect(rex.source.contains("_rexStartAsyncOnMain(context: context, complete: complete) { @MainActor in"))
    #expect(rex.source.contains("map(_:[String],with:(String) throws->String) throws->[String][buffer]"))
    #expect(rex.source.contains("load(_:String,with:(String) async throws->String) async throws->String[async]"))
    #expect(rex.source.contains("return try await f1.callAsync(p0)"))
    // A closure of primitives only calls Rust with its values in slots; any other encodes them.
    #expect(rex.source.contains("let _: RexVoid? = try? f1.callSlots(p0)"))
    #expect(rex.source.contains("return try f1.call(p0)"))
  }

  @Test
  func `Unmarked @Rex members drop Expo's @JavaScriptActor stamp, @JS members keep it`() {
    let rex = expand(
      """
      @RexModule
      public final class Clipboard {
        @Rex func read() -> String? { nil }
        @JS func view() -> String { "" }
      }
      """,
      specs: rexExpoSpecs
    )
    #expect(rex.source.contains("  func read() -> String? { nil }"))
    #expect(rex.source.contains("@JavaScriptActor func view() -> String"))
    #expect(rex.diagnostics.isEmpty)
  }

  @Test
  func `The Rust half without Expo`() {
    assertExpansion(
      """
      @RexModule
      public final class Clipboard {
        @Rex func add(a: Int, b: Int) -> Int { a + b }
        @Rex func echo(_ text: String) -> String { text }
        @Rex func pick(delay: Int) async throws -> String { "" }
        @Rex var ready: Bool { true }
        @Event var changed: (ClipboardChange) -> Void
        #if canImport(ExpoModulesCore)
        @JS func describe(value: JavaScriptValue) -> String { "" }
        #endif
      }
      """,
      expandedSource: #"""
        public final class Clipboard {
          func add(a: Int, b: Int) -> Int { a + b }
          func echo(_ text: String) -> String { text }
          func pick(delay: Int) async throws -> String { "" }
          var ready: Bool { true }
          var changed: (ClipboardChange) -> Void {
            get {
              return { [dispatcher = self._eventDispatcher] payload in
                dispatcher._dispatch("changed", payload)
              }
            }
          }

          private func _assertTypesConformance_changed() {
            func changed(_: (some RexEncodable).Type) {
            }
            changed(ClipboardChange.self)
          }
          #if canImport(ExpoModulesCore)
          @JS func describe(value: JavaScriptValue) -> String { "" }
          #endif

          nonisolated public static let _rexName = "Clipboard"

          nonisolated public let _rexEvents = RexEventDispatcher(module: "Clipboard")

          nonisolated public var _eventDispatcher: RexEventDispatcher {
            _rexEvents
          }

          nonisolated public required init() {
          }

          nonisolated public static func _rexCreate() -> any RexModule {
            Clipboard()
          }

          nonisolated public static let _rexVTable = RexVTable(
            signature: "rex1;Clipboard;add(a:Int,b:Int)->Int[direct];echo(_:String)->String[buffer];pick(delay:Int) async throws->String[async];get ready()->Bool[direct];event changed(ClipboardChange)",
            layouts: [_rexLayoutOf((Int).self), _rexLayoutOf((String).self), _rexLayoutOf((Bool).self), _rexLayoutOf((ClipboardChange).self)],
            instance: {
              _rexInstancePointer(Clipboard.self)
            },
            entries: [
              unsafeBitCast(
                { (s, a0, a1) in
                  _rexSelf(s, as: Clipboard.self).add(a: a0, b: a1)
                } as @convention(c) (UnsafeRawPointer, Int, Int) -> Int,
                to: UnsafeRawPointer.self
              ),
              unsafeBitCast(
                { (s, args, count, out) in
                  _rexCall(out) {
                    var reader = RexReader(args, count)
                    let a0: String = try _rexDecode(&reader)
                    return _rexSelf(s, as: Clipboard.self).echo(a0)
                  }
                } as @convention(c) (UnsafeRawPointer, UnsafeRawPointer?, Int, UnsafeMutablePointer<rex_buf>) -> Int32,
                to: UnsafeRawPointer.self
              ),
              unsafeBitCast(
                { (s, args, count, context, complete) in
                  let module = _rexSelf(s, as: Clipboard.self)
                  let a0: Int
                  do {
                    var reader = RexReader(args, count)
                    a0 = try _rexDecode(&reader)
                  } catch {
                    return _rexFailDecoding(error, context: context, complete: complete)
                  }
                  return _rexStartAsync(context: context, complete: complete) {
                    return try await module.pick(delay: a0)
                  }
                } as @convention(c) (UnsafeRawPointer, UnsafeRawPointer?, Int, UnsafeMutableRawPointer?, rex_complete_fn) -> UnsafeMutableRawPointer?,
                to: UnsafeRawPointer.self
              ),
              unsafeBitCast(
                { (s) in
                  _rexSelf(s, as: Clipboard.self).ready
                } as @convention(c) (UnsafeRawPointer) -> Bool,
                to: UnsafeRawPointer.self
              )
            ]
          )
        }

        @_cdecl("rex_apple_Clipboard_vtable")
        nonisolated public func _rexVTable_Clipboard() -> UnsafeRawPointer {
          return Clipboard._rexVTable.pointer
        }

        extension Clipboard: nonisolated RexModule {
        }

        extension Clipboard: @unchecked Sendable {
        }
        """#,
      specs: rexOnlySpecs
    )
  }

  @Test
  func `A sync @MainActor @Rex member runs in place on the main thread and fails elsewhere, naming itself`() {
    let rex = expand(
      """
      @RexModule
      public final class Clipboard {
        @MainActor var text = ""
        @MainActor @Rex func peek(prefix: String) -> String { prefix + text }
      }
      """,
      specs: rexOnlySpecs
    )
    #expect(rex.diagnostics.isEmpty, "\(rex.diagnostics)")
    // The buffer ABI, since it can fail; the call goes through `_rexOnMain`, which checks the thread.
    #expect(rex.source.contains("@MainActor peek(prefix:String)->String[buffer]"), "\(rex.source)")
    #expect(rex.source.contains("_rexOnMain(\"Clipboard.peek\") {"), "\(rex.source)")
    #expect(rex.source.contains("let _rexCaptured = _RexUnchecked((_rexSelf(s, as: Clipboard.self), a0))"), "\(rex.source)")
  }

  @Test
  func `A @Rex member with a JavaScript-only type is an error with a Fix-It to @JS`() {
    let rex = expand(
      """
      @RexModule
      public final class Clipboard {
        @Rex func describe(value: JavaScriptValue) -> String { "" }
        @Rex func call(back: ((String) -> Void)?) {}
        @Rex func ask(_ question: (String) -> String) {}
        @Rex @JavaScriptActor func ui() {}
        @Rex @MainActor var title: String { "" }
        @Rex @DatabaseActor func rename() {}
        #if DEBUG
        @Rex func debug() {}
        #endif
      }
      """,
      specs: rexOnlySpecs
    )
    #expect(
      rex.diagnostics.contains {
        $0.hasPrefix("3:3 error 'JavaScriptValue' exists only in JavaScript, so Rust can't call this member. Mark it @JS")
          && $0.contains("3:3 -> '@JS'")
      },
      "\(rex.diagnostics)"
    )
    #expect(rex.diagnostics.contains { $0.hasPrefix("4:24 error A @Rex member takes a closure only as a parameter, not optional") }, "\(rex.diagnostics)")
    #expect(rex.diagnostics.contains { $0.hasPrefix("5:29 error A closure parameter of a @Rex member that returns a value must be 'throws'") }, "\(rex.diagnostics)")
    #expect(rex.diagnostics.contains { $0.hasPrefix("6:8 error A @Rex member can't be isolated to 'JavaScriptActor'") }, "\(rex.diagnostics)")
    #expect(rex.diagnostics.contains { $0.hasPrefix("7:8 error A @Rex property can't be isolated to 'MainActor'") }, "\(rex.diagnostics)")
    #expect(rex.diagnostics.contains { $0.hasPrefix("8:8 error A @Rex function isolated to 'DatabaseActor' must be 'async'") }, "\(rex.diagnostics)")
    #expect(rex.diagnostics.contains { $0.hasPrefix("10:3 error A @Rex member can't be declared inside '#if'") })
    #expect(rex.diagnostics.count == 7, "\(rex.diagnostics)")
  }

  @Test
  func `A closure parameter of more than eight arguments is an error that says to pass a record`() {
    let rex = expand(
      """
      @RexModule
      public final class Wide {
        @Rex func eight(_ f: (Int, Int, Int, Int, Int, Int, Int, Int) throws -> Int) {}
        @Rex func nine(_ f: (Int, Int, Int, Int, Int, Int, Int, Int, Int) throws -> Int) {}
        @Rex func many(a: Int, b: Int, c: Int, d: Int, e: Int, f: Int, g: Int, h: Int, i: Int, j: Int) -> Int { a }
      }
      """,
      specs: rexOnlySpecs
    )
    // A Swift member has no argument limit; a closure has Rust's.
    #expect(rex.diagnostics.count == 1, "\(rex.diagnostics)")
    #expect(
      rex.diagnostics.contains {
        $0.hasPrefix("4:23 error A closure parameter of a @Rex member takes at most 8 arguments, as a Rust closure does, and this one takes 9: pass a @RexRecord that holds them instead")
      },
      "\(rex.diagnostics)"
    )
  }

  @Test
  func `Expo's diagnostics on the rewritten class land on the user's source`() {
    // `@JS` on a static member is Expo's diagnostic; `@Rex` and `@JS` share it through the rewrite.
    let rex = expand(
      """
      @RexModule
      public final class Clipboard {
        @Rex nonisolated func a<T>(_ x: T) {}
      }
      """,
      specs: rexExpoSpecs
    )
    let expo = expand(
      """
      @ExpoModule
      public final class Clipboard {
        @JS  nonisolated func a<T>(_ x: T) {}
      }
      """,
      specs: expoSpecs
    )
    #expect(!expo.diagnostics.isEmpty)
    #expect(rex.diagnostics.filter { !$0.contains("Rex") && !$0.contains("Rust") } == expo.diagnostics, "\(rex.diagnostics) \(expo.diagnostics)")
  }

  @Test
  func `@RexRecord is Expo's @Record plus the binary encoding`() {
    let source = """
      @RexRecord
      public struct ClipItem {
        var text: String = ""
        var tags: [String] = []
      }
      """
    let rex = expand(source, specs: rexExpoSpecs)
    let expo = expand(source.replacingOccurrences(of: "@RexRecord", with: "@Record"), specs: expoSpecs)
    #expect(rex.diagnostics == expo.diagnostics)
    #expect(rex.source.contains("nonisolated public func rexEncode(into writer: inout RexWriter) {"))
    #expect(rex.source.contains("extension ClipItem: nonisolated RexEncodable, nonisolated RexDecodable, Sendable {"))
    #expect(removingRexHalf(rex.source) == normalized(expo.source))
  }

  // Before this check a field without a written type was skipped: Rust, the manifest and Node never saw it, and
  // nothing said so (found in an early adopter's trial).
  @Test(arguments: [rexExpoSpecs, rexOnlySpecs])
  func `A @RexRecord field without a type annotation is an error naming the field`(specs: [String: MacroSpec]) {
    let rex = expand(
      """
      @RexRecord
      public struct Focus {
        var window: String = ""
        var focused = false
        var a = 1, b: Int = 2
        static var shared = 0
        var computed: Int { 1 }
      }
      """,
      specs: specs
    )
    let untyped = rex.diagnostics.filter { $0.contains("has no type annotation") }
    #expect(untyped.count == 2, "\(rex.diagnostics)")
    #expect(untyped.contains { $0.hasPrefix("4:7 error @RexRecord 'Focus': the field 'focused' has no type annotation") }, "\(untyped)")
    #expect(untyped.contains { $0.contains("the field 'a' has no type annotation") }, "\(untyped)")
  }

  @Test
  func `A SharedRef crosses to Rust by itself: decoded through its box, which checks the class`() {
    let rex = expand(
      """
      @RexModule
      public final class Store {
        @Rex func make() -> SharedRef<Item> { SharedRef(Item()) }
        @Rex func name(of item: SharedRef<Item>?) -> String { "" }
        @Rex func with(_ use: (SharedRef<Item>) throws -> Int) throws -> Int { 0 }
        @Rex func from(_ make: () throws -> SharedRef<Item>?) throws {}
        @Rex func later(_ item: SharedRef<Item>) async -> Int { 0 }
        @Event var onItem: (SharedRef<Item>) -> Void
      }
      """,
      specs: rexOnlySpecs
    )
    #expect(rex.diagnostics.isEmpty, "\(rex.diagnostics)")
    #expect(rex.source.contains("make()->SharedRef<Item>[buffer]"), "\(rex.source)")
    #expect(rex.source.contains("let a0: SharedRef<Item>? = (try _rexDecode(&reader) as _RexOptionalRef<Item>).value"), "\(rex.source)")
    #expect(rex.source.contains("a0 = (try _rexDecode(&reader) as _RexRef<Item>).value"), "\(rex.source)")
    #expect(rex.source.contains("return (try f0.call() as _RexOptionalRef<Item>).value"), "\(rex.source)")
    // Into an async member's task through an unchecked box: Expo's SharedRef isn't Sendable.
    #expect(rex.source.contains("let a0Box = _RexUnchecked(a0)"), "\(rex.source)")
    #expect(rex.source.contains("let a0 = a0Box.value"), "\(rex.source)")
  }

  @Test
  func `A SharedRef inside another type or an async closure is an error, an async result is not`() {
    let rex = expand(
      """
      @RexModule
      public final class Store {
        @Rex func all() -> [SharedRef<Item>] { [] }
        @Rex func make() async -> SharedRef<Item> { SharedRef(Item()) }
        @MainActor @Rex func first() -> SharedRef<Item>? { nil }
        @Rex func each(_ use: @Sendable (SharedRef<Item>) async throws -> Int) async throws {}
        @Rex var current: SharedRef<Item> { get async { SharedRef(Item()) } }
        @Rex func keyed(_ items: [String: SharedRef<Item>]) {}
        @Rex func fine(_ item: SharedRef<Item>) -> SharedRef<Item> { item }
      }
      """,
      specs: rexOnlySpecs
    )
    // Inside another type, or through an async closure: errors. As an async or `@MainActor` member's result, or an
    // async property: fine, since Rust adopts the retain Swift gives when the call completes, awaited or not.
    let position = rex.diagnostics.filter { $0.contains("A SharedRef crosses to Rust only by itself") }
    #expect(position.count == 3, "\(rex.diagnostics)")
    for line in [3, 6, 8] {
      #expect(position.contains { $0.hasPrefix("\(line):") }, "line \(line): \(position)")
    }
    #expect(rex.source.contains("return _RexUnchecked(await module.make())"), "\(rex.source)")
    #expect(rex.source.contains("fine(_:SharedRef<Item>)->SharedRef<Item>[buffer]"), "\(rex.source)")
  }

  @Test
  func `A SharedRef field of a @RexRecord is an error naming the field`() {
    let rex = expand(
      """
      @RexRecord
      public struct Entry {
        var item: SharedRef<Item>? = nil
      }
      """,
      specs: rexOnlySpecs
    )
    #expect(rex.diagnostics.contains { $0.contains("@RexRecord 'Entry': the field 'item'") }, "\(rex.diagnostics)")
  }
}

@Suite("Superset of @ExpoModule")
struct RexSupersetTests {
  /// Every module source of Expo's own macro tests, expanded with `@ExpoModule` swapped for
  /// `@RexModule`: the expansion without the Rust half, and the diagnostics, must be Expo's.
  @Test
  func `Expo's macro test modules expand the same under @RexModule`() throws {
    let fixtures = expoModuleFixtures()
    #expect(fixtures.count > 100)
    var passed = 0
    var rejected = 0
    var nested = 0
    var subclasses = 0
    var failures: [String] = []
    for fixture in fixtures {
      let expo = expand(fixture.source, specs: expoSpecs)
      // Spelled with a trailing space so that diagnostics on the attribute's line keep their columns.
      let rexSource = fixture.source.replacingOccurrences(of: bareExpoModule, with: "@RexModule ", options: .regularExpression)
      let rex = expand(rexSource, specs: rexExpoSpecs)
      let sameSource = removingRexHalf(rex.source) == normalized(expo.source)
      // Rex adds its own checks of the module (for example a class nested in another type has no C
      // symbol), which Expo doesn't report; compare Expo's diagnostics.
      let rexDiagnostics = rex.diagnostics
        .filter { !$0.contains("Rust") && !$0.contains("A @RexModule class") }
        .map { $0.replacingOccurrences(of: "@RexModule ", with: "@ExpoModule").replacingOccurrences(of: "@RexModule", with: "@ExpoModule").replacingOccurrences(of: #" +\n"#, with: "\n", options: .regularExpression) }
      let sameDiagnostics = rexDiagnostics == expo.diagnostics
      if rex.diagnostics.contains(where: { $0.contains("A @RexModule class can't inherit") }) { rejected += 1 }
      if fixture.source.range(of: #"class \w+\s*:\s*(ExpoModulesCore\.)?(Base)?Module\b"#, options: .regularExpression) != nil { subclasses += 1 }
      if rex.diagnostics.contains(where: { $0.contains("A @RexModule class must be declared at the top level") }) { nested += 1 }
      if sameSource && sameDiagnostics {
        passed += 1
      } else {
        if failures.isEmpty, let dump = ProcessInfo.processInfo.environment["REX_SUPERSET_DUMP"] {
          try? "REX\n\(removingRexHalf(rex.source))\nEXPO\n\(normalized(expo.source))".write(toFile: dump, atomically: true, encoding: .utf8)
        }
        failures.append(
          "\(fixture.file):\(fixture.line) source \(sameSource ? "same" : "DIFFERENT"), diagnostics \(sameDiagnostics ? "same" : "DIFFERENT: rex \(rexDiagnostics) expo \(expo.diagnostics)")"
        )
      }
    }
    let report = "\(passed) of \(fixtures.count) module sources of Expo's tests expand the same under @RexModule (the JavaScript half and Expo's diagnostics). \(subclasses) of them subclass Module; Rex rejects \(rejected) for subclassing Module and \(nested) for a module class nested in a type.\n"
      + failures.joined(separator: "\n")
    let reportPath = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("superset-report.txt")
    try report.write(to: reportPath, atomically: true, encoding: .utf8)
    print(report)
    #expect(failures.isEmpty, "\(failures.count) differ; see \(reportPath.path)")
    #expect(rejected == 0)
  }
}
