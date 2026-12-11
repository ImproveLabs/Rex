import Foundation
import SwiftParser
import Testing

@testable import ExpoModulesCLI

/// Parses a source string and returns the detections the visitor records for it, considering all
/// macros by default. The file name is fixed so location assertions are stable; only `line`/`column`
/// vary per test. `platform`/`defines` form the configuration `#if` conditions are evaluated
/// against; the default answers nothing, matching a scan invoked without options.
private func detect(
  _ source: String,
  macros: Set<DetectedMacro> = Set(DetectedMacro.allCases),
  platform: String? = nil,
  defines: Set<String> = []
) -> [Detection] {
  return visit(source, macros: macros, platform: platform, defines: defines).detections
}

/// `detect`, but returning the whole visitor so tests can also assert on the `#if` warnings.
private func visit(
  _ source: String,
  macros: Set<DetectedMacro> = Set(DetectedMacro.allCases),
  platform: String? = nil,
  defines: Set<String> = []
) -> DetectionVisitor {
  let tree = Parser.parse(source: source)
  let visitor = DetectionVisitor(
    file: "Test.swift",
    tree: tree,
    detectedMacros: macros,
    configuration: platform.map { ScanBuildConfiguration(platform: $0, defines: defines) }
  )
  visitor.walk(tree)
  return visitor
}

/// Convenience matching the production pre-filter: builds the pre-filter for `macros` (all by default)
/// and tests whether the source might contain one.
private func mightContainMacro(in source: String, macros: Set<DetectedMacro> = Set(DetectedMacro.allCases)) -> Bool {
  return mightContainMacro(in: source, prefilter: MacroPrefilter(macros: macros))
}

@Suite("Scanner detection")
struct DetectionVisitorTests {
  @Test
  func `Detects a top-level @ExpoModule class`() throws {
    let detections = detect(
      """
      @ExpoModule
      final class GreeterModule {}
      """
    )
    #expect(detections.count == 1)
    let detection = try #require(detections.first)
    #expect(detection.macro == .expoModule)
    #expect(detection.name == "GreeterModule")
    #expect(detection.declarationKind == "class")
    #expect(detection.jsName == nil)
    #expect(detection.arguments.isEmpty)
    // The location points at the declaration's leading attribute, i.e. the `@ExpoModule` line.
    #expect(detection.line == 1)
  }

  @Test
  func `Detects a top-level @SharedObject class`() {
    let detections = detect(
      """
      @SharedObject
      final class Cache: SharedObject {}
      """
    )
    #expect(detections.count == 1)
    #expect(detections.first?.macro == .sharedObject)
    #expect(detections.first?.name == "Cache")
  }

  @Test
  func `Detects a top-level @ExpoView class with its props type`() throws {
    let detections = detect(
      """
      @ExpoView<CardProps>
      public final class CardView: ExpoNativeView {}
      """
    )
    #expect(detections.count == 1)
    let detection = try #require(detections.first)
    #expect(detection.macro == .expoView)
    #expect(detection.name == "CardView")
    #expect(detection.genericArgument == "CardProps")
    #expect(detection.arguments.isEmpty)
  }

  @Test
  func `Detects an attribute qualified with ExpoModulesCore, with its generic argument`() throws {
    let detections = detect(
      """
      @ExpoModulesCore.ExpoView<CardProps>
      public final class CardView: ExpoNativeView {}

      @ExpoModulesCore.ExpoModule("Cards")
      public final class CardModule {}

      // Only the module that declares the macros qualifies them.
      @Other.ExpoView<CardProps>
      public final class OtherView: ExpoNativeView {}
      """
    )
    #expect(detections.map(\.name) == ["CardView", "CardModule"])
    #expect(detections.map(\.macro) == [.expoView, .expoModule])
    #expect(detections.first?.genericArgument == "CardProps")
    #expect(detections.last?.jsName == "Cards")
  }

  @Test
  func `Detects a top-level @ViewProps struct`() {
    let detections = detect(
      """
      @ViewProps
      struct CardProps {
        var title = ""
      }
      """
    )
    #expect(detections.map(\.macro) == [.viewProps])
    #expect(detections.first?.genericArgument == nil)
  }

  @Test
  func `Detects a top-level @ExpoModule struct`() {
    let detections = detect(
      """
      @ExpoModule
      struct Bare {}
      """
    )
    #expect(detections.first?.declarationKind == "struct")
  }

  @Test
  func `Detects a top-level @Record struct`() {
    let detections = detect(
      """
      @Record
      struct Options {
        var name: String
        var count: Int = 0
      }
      """
    )
    #expect(detections.count == 1)
    #expect(detections.first?.macro == .record)
    #expect(detections.first?.name == "Options")
    #expect(detections.first?.declarationKind == "struct")
    #expect(detections.first?.arguments.isEmpty == true)
  }

  @Test(arguments: [
    ("open", "open"),
    ("public", "public"),
    ("package", "package"),
    ("internal", "internal"),
    ("fileprivate", "fileprivate"),
    ("private", "private"),
  ])
  func `Records the spelled access level`(modifier: String, expected: String) {
    let detections = detect(
      """
      @ExpoModule
      \(modifier) final class GreeterModule {}
      """
    )
    #expect(detections.first?.accessLevel == expected)
  }

  @Test
  func `Defaults the access level to internal when none is spelled`() {
    let detections = detect(
      """
      @ExpoModule
      final class GreeterModule {}
      """
    )
    #expect(detections.first?.accessLevel == "internal")
  }

  @Test
  func `Ignores @JS members nested in a type body`() {
    let detections = detect(
      """
      @ExpoModule
      final class GreeterModule {
        @JS
        func greet(name: String) -> String { "Hi" }

        @JS
        var status: String { "ok" }
      }
      """
    )
    // Only the top-level class is reported; the nested @JS members are not.
    #expect(detections.count == 1)
    #expect(detections.first?.macro == .expoModule)
  }

  @Test
  func `Ignores a nested type even when it carries a recognized macro`() {
    let detections = detect(
      """
      enum Namespace {
        @SharedObject
        final class Cache: SharedObject {}
      }
      """
    )
    #expect(detections.isEmpty)
  }

  @Test
  func `Captures the positional string argument as jsName and as an argument`() throws {
    let detections = detect(
      """
      @ExpoModule("Greeter")
      final class GreeterModule {}
      """
    )
    let detection = try #require(detections.first)
    #expect(detection.jsName == "Greeter")
    #expect(detection.arguments == [MacroArgument(label: nil, value: "\"Greeter\"")])
  }

  @Test
  func `Captures positional and labeled arguments in source order`() throws {
    let detections = detect(
      """
      @ExpoModule("Greeter", classes: [Cache.self, Store.self])
      final class GreeterModule {}
      """
    )
    let detection = try #require(detections.first)
    #expect(detection.jsName == "Greeter")
    #expect(
      detection.arguments == [
        MacroArgument(label: nil, value: "\"Greeter\""),
        MacroArgument(label: "classes", value: "[Cache.self, Store.self]"),
      ]
    )
  }

  @Test
  func `A bare attribute has no arguments and no jsName`() {
    let detections = detect(
      """
      @ExpoModule
      final class GreeterModule {}
      """
    )
    #expect(detections.first?.arguments.isEmpty == true)
    #expect(detections.first?.jsName == nil)
  }

  @Test
  func `Ignores unannotated top-level declarations`() {
    let detections = detect(
      """
      final class PlainClass {}
      struct PlainStruct {}
      @objc final class ObjCClass {}
      """
    )
    #expect(detections.isEmpty)
  }

  @Test
  func `Does not match a macro name appearing inside a string literal`() {
    let detections = detect(
      """
      let source = "@ExpoModule final class Fake {}"
      """
    )
    #expect(detections.isEmpty)
  }

  @Test
  func `Detects multiple top-level types in one file`() {
    let detections = detect(
      """
      @ExpoModule
      final class ModuleA {}

      @SharedObject
      final class ObjectB: SharedObject {}
      """
    )
    #expect(detections.map(\.name) == ["ModuleA", "ObjectB"])
    #expect(detections.map(\.macro) == [.expoModule, .sharedObject])
  }
}

@Suite("Macro pre-filter")
struct MacroPrefilterTests {
  @Test
  func `Recognizes each spelled macro attribute`() {
    #expect(mightContainMacro(in: "@ExpoModule\nclass M {}"))
    #expect(mightContainMacro(in: "@SharedObject\nclass C: SharedObject {}"))
    #expect(mightContainMacro(in: "struct S {\n  @JS func f() {}\n}"))
    #expect(mightContainMacro(in: "@Record\nstruct Options {}"))
    #expect(mightContainMacro(in: "@Union\nenum Source { case text(String) }"))
    #expect(mightContainMacro(in: "@ExpoView<CardProps>\nclass CardView: ExpoNativeView {}"))
    #expect(mightContainMacro(in: "@ViewProps\nstruct CardProps {}"))
  }

  @Test
  func `Recognizes each attribute qualified with ExpoModulesCore`() {
    #expect(mightContainMacro(in: "@ExpoModulesCore.ExpoView<CardProps>\nclass CardView: ExpoNativeView {}"))
    #expect(mightContainMacro(in: "@ExpoModulesCore.ExpoModule\nclass M {}"))
    // A bare name without the `@` isn't matched, so a file that only mentions a view class isn't parsed.
    #expect(!mightContainMacro(in: "class CardView: ExpoView {}\nlet module = ExpoModulesCore.self"))
  }

  @Test
  func `Skips source with no macro attribute`() {
    #expect(!mightContainMacro(in: "final class Plain {}\nlet x = 1"))
  }

  @Test
  func `Does not collide with similar bare identifiers`() {
    // `JS` appears as a substring here, but only inside identifiers — not as the `@JS` attribute,
    // which is what keeps the `@`-prefixed pattern from force-parsing every file that uses JSON.
    #expect(!mightContainMacro(in: "let data = JSONDecoder()\nstruct JSValue {}"))
  }

  @Test
  func `Over-approximates: matches the attribute inside a string literal`() {
    // A false positive here is acceptable, the file is parsed and then yields no detections.
    #expect(mightContainMacro(in: #"let s = "@ExpoModule""#))
  }

  @Test
  func `Admits a bare conformance name alongside the attributes`() {
    let prefilter = MacroPrefilter(macros: [.expoModule], conformances: ["Enumerable"])
    // The conformance has no `@`, so it must match bare. An enum in a file of its own carries no
    // macro attribute at all, and would otherwise never be parsed.
    #expect(mightContainMacro(in: "enum Status: String, Enumerable { case a }", prefilter: prefilter))
    #expect(mightContainMacro(in: "@ExpoModule\nclass M {}", prefilter: prefilter))
    #expect(!mightContainMacro(in: "enum Status: String { case a }", prefilter: prefilter))
  }

  @Test
  func `Matches a freestanding macro only after a #`() {
    let prefilter = MacroPrefilter(attributeNames: ["JS"], freestandingNames: ["script"])
    #expect(mightContainMacro(in: "func f() -> String {\n  #script(\"return 1;\")\n}", prefilter: prefilter))
    #expect(!mightContainMacro(in: "@script\nfunc f() {}", prefilter: prefilter))
    #expect(!mightContainMacro(in: "let script = \"\"", prefilter: prefilter))
    #expect(!mightContainMacro(in: "#JS\nfunc f() {}", prefilter: prefilter))
  }

  @Test
  func `Matches only the attributes when no conformance is given`() {
    let prefilter = MacroPrefilter(macros: Set(DetectedMacro.allCases))
    // `scan-packages` passes no conformances, so an Enumerable enum doesn't force a parse there.
    #expect(!mightContainMacro(in: "enum Status: String, Enumerable { case a }", prefilter: prefilter))
  }
}

@Suite("#if evaluation")
struct IfConfigTests {
  @Test
  func `Detects a module inside a matching os condition`() {
    let source = """
      #if os(tvOS)
      @ExpoModule
      final class TVModule {}
      #endif
      """
    #expect(detect(source, platform: "tvOS").map(\.name) == ["TVModule"])
    // The comparison is case-insensitive, matching how the platform is spelled by the caller.
    #expect(detect(source, platform: "tvos").map(\.name) == ["TVModule"])
    #expect(detect(source, platform: "iOS").isEmpty)
  }

  @Test
  func `Follows the active branch of an #if / #else`() {
    let source = """
      #if os(macOS)
      @ExpoModule
      final class MacModule {}
      #else
      @ExpoModule
      final class DefaultModule {}
      #endif
      """
    #expect(detect(source, platform: "macOS").map(\.name) == ["MacModule"])
    #expect(detect(source, platform: "iOS").map(\.name) == ["DefaultModule"])
  }

  @Test
  func `Evaluates custom flags from defines, including in compound conditions`() {
    let source = """
      #if DEBUG && os(iOS)
      @ExpoModule
      final class DebugModule {}
      #endif
      """
    #expect(detect(source, platform: "iOS", defines: ["DEBUG"]).map(\.name) == ["DebugModule"])
    #expect(detect(source, platform: "iOS").isEmpty)
    #expect(detect(source, platform: "macOS", defines: ["DEBUG"]).isEmpty)
  }

  @Test
  func `Detects a module nested in #if blocks`() {
    let source = """
      #if os(iOS)
      #if DEBUG
      @ExpoModule
      final class NestedModule {}
      #endif
      #endif
      """
    #expect(detect(source, platform: "iOS", defines: ["DEBUG"]).map(\.name) == ["NestedModule"])
    #expect(detect(source, platform: "iOS").isEmpty)
  }

  @Test
  func `Without a platform, reports declarations from every branch and evaluates nothing`() {
    let visitor = visit(
      """
      #if os(iOS)
      @ExpoModule
      final class IosModule {}
      #else
      @ExpoModule
      final class OtherModule {}
      #endif

      #if canImport(SomeVendoredSDK) && DEBUG
      @ExpoModule
      final class UnanswerableModule {}
      #endif
      """
    )
    #expect(visitor.detections.map(\.name) == ["IosModule", "OtherModule", "UnanswerableModule"])
    #expect(visitor.warnings.isEmpty)
  }

  @Test
  func `Without a platform, reports declarations nested in #if blocks`() {
    let detections = detect(
      """
      #if os(macOS)
      #if DEBUG
      @ExpoModule
      final class NestedModule {}
      #endif
      #endif
      """
    )
    #expect(detections.map(\.name) == ["NestedModule"])
  }

  @Test
  func `A condition the scan can't answer skips the region and warns`() {
    let visitor = visit(
      """
      #if canImport(SomeVendoredSDK)
      @ExpoModule
      final class VendoredModule {}
      #endif
      """,
      platform: "iOS"
    )
    #expect(visitor.detections.isEmpty)
    #expect(visitor.warnings.first?.message.contains("canImport(SomeVendoredSDK)") == true)
  }

  @Test
  func `Answers canImport of a curated SDK framework from the platform`() {
    let source = """
      #if canImport(UIKit)
      @ExpoModule
      final class UIKitModule {}
      #else
      @ExpoModule
      final class FallbackModule {}
      #endif
      """
    #expect(detect(source, platform: "tvOS").map(\.name) == ["UIKitModule"])
    #expect(detect(source, platform: "iOS").map(\.name) == ["UIKitModule"])
    // macOS has AppKit, not UIKit, so the #else branch activates. No warning either way.
    #expect(detect(source, platform: "macOS").map(\.name) == ["FallbackModule"])
    #expect(visit(source, platform: "macOS").warnings.isEmpty)
  }

  @Test
  func `Answers the object file format as Mach-O`() {
    let source = """
      #if objectFormat(COFF)
      @ExpoModule
      final class COFFModule {}
      #elseif objectFormat(MachO)
      @ExpoModule
      final class MachOModule {}
      #endif
      """
    #expect(detect(source, platform: "iOS").map(\.name) == ["MachOModule"])
    #expect(visit(source, platform: "iOS").warnings.isEmpty)
  }

  @Test
  func `canImport stays unanswerable with a version or for a submodule`() {
    let versioned = visit(
      "#if canImport(UIKit, _version: 2)\n@ExpoModule\nfinal class M {}\n#endif",
      platform: "iOS"
    )
    #expect(versioned.detections.isEmpty)
    #expect(versioned.warnings.count == 1)

    let submodule = visit(
      "#if canImport(UIKit.UIGestureRecognizerSubclass)\n@ExpoModule\nfinal class M {}\n#endif",
      platform: "iOS"
    )
    #expect(submodule.detections.isEmpty)
    #expect(submodule.warnings.count == 1)
  }

  @Test
  func `An unconditional module produces no warnings`() {
    let visitor = visit(
      """
      @ExpoModule
      final class PlainModule {}
      """
    )
    #expect(visitor.detections.count == 1)
    #expect(visitor.warnings.isEmpty)
  }

  @Test
  func `Does not invert an unanswerable condition with ! or fall through to #else or #elseif`() {
    let negated = visit(
      """
      #if !targetEnvironment(simulator)
      @ExpoModule
      final class DeviceModule {}
      #endif
      """,
      platform: "iOS"
    )
    #expect(negated.detections.isEmpty)
    #expect(negated.warnings.count == 1)

    let withElse = visit(
      """
      #if targetEnvironment(simulator)
      @ExpoModule
      final class SimModule {}
      #else
      @ExpoModule
      final class FallbackModule {}
      #endif
      """,
      platform: "iOS"
    )
    #expect(withElse.detections.isEmpty)
    #expect(withElse.warnings.count == 1)

    let withElseIf = visit(
      """
      #if canImport(SomeVendoredSDK)
      @ExpoModule
      final class VendoredModule {}
      #elseif os(iOS)
      @ExpoModule
      final class IOSModule {}
      #endif
      """,
      platform: "iOS"
    )
    #expect(withElseIf.detections.isEmpty)
    #expect(withElseIf.warnings.count == 1)
  }

  @Test
  func `Short-circuits compound #if conditions with known-true || and known-false &&`() {
    let macOrCatalyst = """
      #if os(macOS) || targetEnvironment(macCatalyst)
      @ExpoModule
      final class DesktopModule {}
      #endif
      """
    let macVisitor = visit(macOrCatalyst, platform: "macOS")
    #expect(macVisitor.detections.map(\.name) == ["DesktopModule"])
    #expect(macVisitor.warnings.isEmpty)
    let iosVisitor = visit(macOrCatalyst, platform: "iOS")
    #expect(iosVisitor.detections.isEmpty)
    #expect(iosVisitor.warnings.count == 1)

    let reversedOr = """
      #if targetEnvironment(macCatalyst) || os(macOS)
      @ExpoModule
      final class ReversedDesktopModule {}
      #endif
      """
    let reversedMac = visit(reversedOr, platform: "macOS")
    #expect(reversedMac.detections.map(\.name) == ["ReversedDesktopModule"])
    #expect(reversedMac.warnings.isEmpty)

    let knownFalseAnd = """
      #if os(macOS) && targetEnvironment(simulator)
      @ExpoModule
      final class NeverOnIOSModule {}
      #endif
      """
    let iosAndVisitor = visit(knownFalseAnd, platform: "iOS")
    #expect(iosAndVisitor.detections.isEmpty)
    #expect(iosAndVisitor.warnings.isEmpty)
    let macAndVisitor = visit(knownFalseAnd, platform: "macOS")
    #expect(macAndVisitor.detections.isEmpty)
    #expect(macAndVisitor.warnings.count == 1)

    let precedence = """
      #if os(iOS) || os(macOS) && false
      @ExpoModule
      final class PrecedenceModule {}
      #endif
      """
    #expect(detect(precedence, platform: "iOS").map(\.name) == ["PrecedenceModule"])
    #expect(detect(precedence, platform: "macOS").isEmpty)
  }

  @Test
  func `Ignores #if blocks inside functions, extensions, enums, actors, protocols, and variables`() {
    let visitor = visit(
      """
      @ExpoModule
      public final class MyModule {}

      extension MyModule {
        #if targetEnvironment(simulator)
        func simOnly() {}
        #endif
      }

      func topLevelHelper() {
        #if canImport(SomeInternalLib)
        _ = 1
        #endif
      }

      enum Namespace {
        #if arch(arm64)
        static let value = 1
        #endif
      }

      actor Worker {
        #if hasFeature(StrictConcurrency)
        func run() {}
        #endif
      }

      protocol HelperProtocol {
        #if targetEnvironment(macCatalyst)
        func assist()
        #endif
      }

      let computed: Int = {
        #if canImport(AnotherInternalLib)
        return 1
        #else
        return 0
        #endif
      }()
      """,
      platform: "iOS"
    )
    #expect(visitor.detections.map(\.name) == ["MyModule"])
    #expect(visitor.warnings.isEmpty)
  }

  @Test
  func `Respects @available unavailable attributes on top-level declarations`() {
    let source = """
      @available(tvOS, unavailable)
      @ExpoModule
      public final class NoTVModule {}

      @available(OSX, unavailable)
      @ExpoModule
      public final class NoMacModule {}

      @available(*, unavailable)
      @ExpoModule
      public final class DisabledModule {}
      """
    // Unconditional walk sees all declarations; per-platform walks respect unavailability.
    #expect(detect(source).map(\.name) == ["NoTVModule", "NoMacModule", "DisabledModule"])
    #expect(detect(source, platform: "iOS").map(\.name) == ["NoTVModule", "NoMacModule"])
    #expect(detect(source, platform: "tvos").map(\.name) == ["NoMacModule"])
    #expect(detect(source, platform: "macOS").map(\.name) == ["NoTVModule"])
  }
}

@Suite("Scanning a directory")
struct ScanTests {
  /// Creates a temporary directory tree of `(relativePath, contents)` files, runs `scanPackages` on
  /// it, and removes the tree afterward.
  private func withTree(
    _ files: [(String, String)],
    _ body: (ScanPackagesResult) throws -> Void
  ) throws {
    try withTreeRoot(files) { root in
      try body(scanPackages(paths: [root.path]))
    }
  }

  /// Materializes a temporary tree and hands its root to `body`, removing it afterward.
  private func withTreeRoot(
    _ files: [(String, String)],
    _ body: (URL) throws -> Void
  ) throws {
    let fileManager = FileManager.default
    let root = fileManager.temporaryDirectory.appendingPathComponent(
      "scanner-test-\(ProcessInfo.processInfo.globallyUniqueString)"
    )
    defer { try? fileManager.removeItem(at: root) }

    for (relativePath, contents) in files {
      let url = root.appendingPathComponent(relativePath)
      try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try contents.write(to: url, atomically: true, encoding: .utf8)
    }

    try body(root)
  }

  @Test
  func `Reports detections and stats over a tree`() throws {
    try withTree([
      ("Module.swift", "@ExpoModule\nfinal class MyModule {}"),
      ("Plain.swift", "final class Plain {}"),
      ("Notes.swift", "// just a comment, no macros here"),
    ]) { result in
      #expect(result.modules.map(\.name) == ["MyModule"])
      // Reported paths are absolute: a relative one would get the current directory as its base URL.
      #expect(result.modules.first.map { URL(filePath: $0.file).baseURL == nil } == true)
      #expect(result.schemaVersion == scanPackagesSchemaVersion)
      // All three .swift files are read; only the one mentioning a macro is parsed.
      #expect(result.stats.filesScanned == 3)
      #expect(result.stats.filesParsed == 1)
      #expect(result.stats.durationMs >= 0)
    }
  }

  @Test
  func `Resolves jsName: explicit override, else the class name`() throws {
    try withTree([
      ("Plain.swift", "@ExpoModule\nfinal class PlainModule {}"),
      ("Renamed.swift", "@ExpoModule(\"JSName\")\nfinal class RenamedModule {}"),
    ]) { result in
      let byName = Dictionary(uniqueKeysWithValues: result.modules.map { ($0.name, $0.jsName) })
      // No override -> jsName falls back to the class name.
      #expect(byName["PlainModule"] == "PlainModule")
      // Override -> jsName is the argument.
      #expect(byName["RenamedModule"] == "JSName")
    }
  }

  @Test
  func `scanPackages reports @ExpoModule and @SharedObject, ignoring other macros`() throws {
    let files = [
      ("Module.swift", "@ExpoModule\nfinal class MyModule {}"),
      ("Shared.swift", "@SharedObject(\"JSCache\")\npublic final class Cache: SharedObject {}"),
      ("Options.swift", "@Record\nstruct Options { var name: String }"),
    ]
    try withTreeRoot(files) { root in
      let result = scanPackages(paths: [root.path])
      #expect(result.modules.map(\.name) == ["MyModule"])
      #expect(result.sharedObjects.map(\.name) == ["Cache"])
      #expect(result.sharedObjects.first?.jsName == "JSCache")
      #expect(result.sharedObjects.first?.accessLevel == "public")
      #expect(result.sharedObjects.first?.platforms == ["iOS", "macOS", "tvOS", "watchOS", "visionOS"])
      // @Record files aren't even parsed: the modules pre-filter covers only the two type macros.
      #expect(result.stats.filesParsed == 2)

      // The shared core, given the full macro set, surfaces all three, confirming it's the
      // filter, not the walk, that scopes scanPackages.
      let all = collectDetections(paths: [root.path], macros: Set(DetectedMacro.allCases))
      #expect(all.detections.map(\.name).sorted() == ["Cache", "MyModule", "Options"])
      #expect(all.stats.filesParsed == 3)
    }
  }

  @Test
  func `scanPackages reports @JSClass classes in classes, not as modules`() throws {
    try withTree([
      ("Shape.swift", "@JSClass(\"JSShape\")\npublic final class Shape {}"),
      ("Module.swift", "@ExpoModule(classes: [Shape.self])\npublic final class ShapeModule: Module {}"),
    ]) { result in
      #expect(result.modules.map(\.name) == ["ShapeModule"])
      #expect(result.sharedObjects.isEmpty)
      #expect(result.classes.map(\.name) == ["Shape"])
      #expect(result.classes.first?.jsName == "JSShape")
      #expect(result.classes.first?.accessLevel == "public")
      #expect(result.classes.first?.platforms == ["iOS", "macOS", "tvOS", "watchOS", "visionOS"])
      #expect(result.stats.filesParsed == 2)
    }
  }

  @Test
  func `scanPackages reports a class with both @SharedObject and @JSClass only as a shared object`() throws {
    try withTree([("Cache.swift", "@JSClass\n@SharedObject\npublic final class Cache: SharedObject {}")]) { result in
      #expect(result.sharedObjects.map(\.name) == ["Cache"])
      #expect(result.sharedObjects.first?.platforms == ["iOS", "macOS", "tvOS", "watchOS", "visionOS"])
      #expect(result.classes.isEmpty)
    }
  }

  @Test
  func `scanPackages reports @ExpoView classes in views`() throws {
    try withTree([
      ("CardView.swift", "@ExpoView<CardProps>\npublic final class CardView: ExpoNativeView {}"),
      ("CardProps.swift", "@ViewProps\nstruct CardProps { var title = \"\" }"),
      ("Module.swift", "@ExpoModule(views: [CardView.self])\npublic final class CardModule: Module {}"),
    ]) { result in
      #expect(result.modules.map(\.name) == ["CardModule"])
      #expect(result.sharedObjects.isEmpty)
      #expect(result.views.map(\.name) == ["CardView"])
      // Without a name argument, the JS name is the class name.
      #expect(result.views.first?.jsName == "CardView")
      #expect(result.views.first?.accessLevel == "public")
      #expect(result.views.first?.platforms == ["iOS", "macOS", "tvOS", "watchOS", "visionOS"])
      // The `@ViewProps` file isn't parsed: the modules pre-filter covers only the class macros.
      #expect(result.stats.filesParsed == 2)
    }
  }

  @Test
  func `scanPackages reports the name argument of @ExpoView as the JS name`() throws {
    try withTree([
      ("CardView.swift", "@ExpoView<CardProps>(\"FancyCard\")\npublic final class CardView: ExpoNativeView {}")
    ]) { result in
      #expect(result.views.map(\.name) == ["CardView"])
      #expect(result.views.first?.jsName == "FancyCard")
    }
  }

  @Test
  func `scanPackages reports a view whose attribute is qualified with ExpoModulesCore`() throws {
    try withTree([
      ("CardView.swift", "@ExpoModulesCore.ExpoView<CardProps>\npublic final class CardView: ExpoNativeView {}")
    ]) { result in
      #expect(result.views.map(\.name) == ["CardView"])
      // The pre-filter admits the qualified spelling.
      #expect(result.stats.filesParsed == 1)
    }
  }

  @Test
  func `scanPackages reports only classes, and structs of views`() throws {
    try withTree([
      ("Module.swift", "@ExpoModule\npublic struct StructModule {}"),
      ("Shared.swift", "@SharedObject\npublic struct StructObject {}"),
      ("View.swift", "@ExpoView<Props>\npublic struct StructView: View {}"),
      ("Enum.swift", "@ExpoView<Props>\npublic enum EnumView {}"),
    ]) { result in
      // The macros reject anything but a class, so a struct is never a module or a shared object.
      #expect(result.modules.isEmpty)
      #expect(result.sharedObjects.isEmpty)
      // A struct with `@ExpoView` is a SwiftUI view.
      #expect(result.views.map(\.name) == ["StructView"])
    }
  }

  @Test
  func `scanPackages accepts two generic arguments on SwiftUI structs and rejects them on UIKit classes`() throws {
    try withTree([
      ("StatefulView.swift", "@ExpoView<CardProps, CardState>\npublic struct StatefulView: View {}"),
      ("BadUIKitView.swift", "@ExpoView<CardProps, CardState>\npublic final class BadUIKitView: ExpoNativeView {}"),
      ("BadSwiftUIView.swift", "@ExpoView<CardProps, CardState, Extra>\npublic struct BadSwiftUIView: View {}"),
    ]) { result in
      #expect(result.views.map(\.name) == ["StatefulView"])
    }
  }

  @Test
  func `Prunes .build, Pods, .git, and node_modules directories`() throws {
    try withTree([
      ("Real.swift", "@ExpoModule\nfinal class RealModule {}"),
      (".build/Generated.swift", "@ExpoModule\nfinal class BuildArtifact {}"),
      ("Pods/Vendored.swift", "@ExpoModule\nfinal class Vendored {}"),
      (".git/hooks/Sneaky.swift", "@ExpoModule\nfinal class Sneaky {}"),
      ("node_modules/some-dep/ios/Nested.swift", "@ExpoModule\nfinal class Nested {}"),
    ]) { result in
      // Only the file outside the pruned directories is seen at all.
      #expect(result.modules.map(\.name) == ["RealModule"])
      #expect(result.stats.filesScanned == 1)
      #expect(result.stats.filesParsed == 1)
    }
  }

  @Test
  func `Prunes test and example directories`() throws {
    try withTree([
      ("ios/Real.swift", "@ExpoModule\npublic final class RealModule {}"),
      // Test and example sources are not compiled into the package's product, so a module declared
      // there (even a public one) must not be reported.
      ("ios/Tests/Fixture.swift", "@ExpoModule\npublic final class TestFixtureModule {}"),
      ("ios/UITests/UIFixture.swift", "@ExpoModule\npublic final class UIFixtureModule {}"),
      ("__tests__/JsStyle.swift", "@ExpoModule\npublic final class JsStyleModule {}"),
      ("__mocks__/Mock.swift", "@ExpoModule\npublic final class MockModule {}"),
      ("example/ios/App.swift", "@ExpoModule\npublic final class ExampleAppModule {}"),
      ("examples/basic/Basic.swift", "@ExpoModule\npublic final class BasicExampleModule {}"),
      ("e2e/fixtures/E2E.swift", "@ExpoModule\npublic final class E2EFixtureModule {}"),
    ]) { result in
      #expect(result.modules.map(\.name) == ["RealModule"])
      #expect(result.stats.filesScanned == 1)
    }
  }

  @Test
  func `Resolves each module's platforms from its #if conditions`() throws {
    try withTreeRoot([
      (
        "TV.swift",
        "#if os(tvOS)\n@ExpoModule\nfinal class TVModule {}\n#else\n@ExpoModule\nfinal class NonTVModule {}\n#endif"
      ),
      ("UIKit.swift", "#if canImport(UIKit)\n@ExpoModule\nfinal class UIKitModule {}\n#endif"),
      ("Vendored.swift", "#if canImport(SomeVendoredSDK)\n@ExpoModule\nfinal class VendoredModule {}\n#endif"),
      ("Plain.swift", "@ExpoModule\nfinal class PlainModule {}"),
    ]) { root in
      let result = scanPackages(paths: [root.path])
      let byName = Dictionary(uniqueKeysWithValues: result.modules.map { ($0.name, $0.platforms) })
      // An unconditional module is included by every OS.
      #expect(byName["PlainModule"] == ["iOS", "macOS", "tvOS", "watchOS", "visionOS"])
      #expect(byName["TVModule"] == ["tvOS"])
      #expect(byName["NonTVModule"] == ["iOS", "macOS", "watchOS", "visionOS"])
      // canImport of a curated SDK framework resolves per platform.
      #expect(byName["UIKitModule"] == ["iOS", "tvOS", "watchOS", "visionOS"])
      // An unanswerable condition yields no platforms, and one deduplicated warning explains why.
      #expect(byName["VendoredModule"] == [])
      #expect(result.warnings.count == 1)
      #expect(result.warnings.first?.message.contains("canImport(SomeVendoredSDK)") == true)
      #expect(result.warnings.first?.file.hasSuffix("Vendored.swift") == true)
      #expect(result.warnings.first?.line == 1)
    }
  }

  @Test
  func `Asserted flags shape the platforms of flag-gated modules`() throws {
    try withTreeRoot([
      (
        "Dev.swift",
        "#if DEBUG\n@ExpoModule\nfinal class DevModule {}\n#else\n@ExpoModule\nfinal class ProdModule {}\n#endif"
      ),
      ("DevIos.swift", "#if DEBUG && os(iOS)\n@ExpoModule\nfinal class DevIosModule {}\n#endif"),
    ]) { root in
      // Without asserted flags, a flag is unset, the way an undefined flag behaves in a real build:
      // the modules are still reported, with the platforms of the branches that remain.
      let unset = Dictionary(
        uniqueKeysWithValues: scanPackages(paths: [root.path]).modules.map { ($0.name, $0.platforms) }
      )
      #expect(unset["DevModule"] == [])
      #expect(unset["ProdModule"] == ["iOS", "macOS", "tvOS", "watchOS", "visionOS"])
      #expect(unset["DevIosModule"] == [])

      let debug = Dictionary(
        uniqueKeysWithValues: scanPackages(paths: [root.path], defines: ["DEBUG"]).modules.map {
          ($0.name, $0.platforms)
        }
      )
      #expect(debug["DevModule"] == ["iOS", "macOS", "tvOS", "watchOS", "visionOS"])
      #expect(debug["ProdModule"] == [])
      #expect(debug["DevIosModule"] == ["iOS"])
    }
  }

  @Test
  func `Maps the access level into the output`() throws {
    try withTree([
      ("Public.swift", "@ExpoModule\npublic final class PublicModule {}"),
      ("Unspelled.swift", "@ExpoModule\nfinal class UnspelledModule {}"),
    ]) { result in
      let byName = Dictionary(uniqueKeysWithValues: result.modules.map { ($0.name, $0.accessLevel) })
      #expect(byName["PublicModule"] == "public")
      #expect(byName["UnspelledModule"] == "internal")
    }
  }

  @Test
  func `Keeps backticks on Swift names and strips them from jsName in scanPackages`() throws {
    try withTree([
      (
        "Escaped.swift",
        """
        @ExpoModule
        public final class `default`: Module {}

        @ExpoView<CardProps>
        public struct `switch`: View {}
        """
      )
    ]) { result in
      #expect(result.modules.map(\.name) == ["`default`"])
      #expect(result.modules.map(\.jsName) == ["default"])
      #expect(result.views.map(\.name) == ["`switch`"])
      #expect(result.views.map(\.jsName) == ["switch"])
    }
  }

  @Test
  func `scanPackages skips @ExpoView without a generic props argument`() throws {
    try withTree([
      ("Bad.swift", "@ExpoView\npublic final class MissingPropsView: ExpoNativeView {}"),
      ("Good.swift", "@ExpoView<CardProps>\npublic final class GoodView: ExpoNativeView {}"),
    ]) { result in
      #expect(result.views.map(\.name) == ["GoodView"])
    }
  }

  @Test
  func `scanPackages respects @available unavailable on modules and views`() throws {
    try withTree([
      (
        "Available.swift",
        """
        @available(tvOS, unavailable)
        @ExpoModule
        public final class NoTVModule {}

        @available(*, unavailable)
        @ExpoModule
        public final class DisabledModule {}

        @available(macOS, unavailable)
        @ExpoView<CardProps>
        public final class MobileView: ExpoNativeView {}
        """
      )
    ]) { result in
      let byName = Dictionary(uniqueKeysWithValues: result.modules.map { ($0.name, $0.platforms) })
      #expect(byName["NoTVModule"] == ["iOS", "macOS", "watchOS", "visionOS"])
      #expect(byName["DisabledModule"] == [])
      #expect(result.views.first?.platforms == ["iOS", "tvOS", "watchOS", "visionOS"])
    }
  }

  @Test
  func `scanPackages deduplicates overlapping directory and file paths and strips UTF-8 BOM`() throws {
    let bom = String(decoding: utf8ByteOrderMark, as: UTF8.self)
    try withTreeRoot([
      ("A.swift", bom + "@ExpoModule\npublic final class FirstModule {}"),
      ("Sub/B.swift", "@ExpoModule\npublic final class SecondModule {}"),
    ]) { root in
      let result = scanPackages(paths: [
        root.path + "/",
        root.appendingPathComponent("A.swift").path,
        root.appendingPathComponent("Sub").path,
      ])
      #expect(result.modules.map(\.name) == ["FirstModule", "SecondModule"])
      #expect(result.stats.filesScanned == 2)
      #expect(result.stats.filesParsed == 2)
    }
  }
}
