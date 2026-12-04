import ExpoModulesMacrosCore
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacros
import SwiftSyntaxMacrosGenericTestSupport
import Testing

private let sharedObjectMacroSpecs: [String: MacroSpec] = [
  "JS": MacroSpec(type: JSMacro.self),
  "ExpoModule": MacroSpec(type: ExpoModuleMacro.self, conformances: ["AnyModule"]),
  "SharedObject": MacroSpec(type: SharedObjectMacro.self),
  "Event": MacroSpec(type: EventMacro.self),
  "script": MacroSpec(type: ScriptMacro.self),
]

private func assertExpansion(
  _ original: String,
  expandedSource expected: String,
  diagnostics: [DiagnosticSpec] = [],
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
    macroSpecs: sharedObjectMacroSpecs,
    fixedSource: fixedSource,
    indentationWidth: .spaces(2),
    failureHandler: recordIssue,
    fileID: fileID,
    filePath: filePath,
    line: line,
    column: column
  )
}

@Suite("@SharedObject macro")
struct SharedObjectMacroTests {
  @Test
  func `A class without @JS members emits its class hooks and empty decorator phases`() {
    assertExpansion(
      """
      @SharedObject
      public final class Cache: SharedObject {
      }
      """,
      expandedSource: """
        public final class Cache: SharedObject {

          nonisolated public override class var _jsName: String {
            "Cache"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Cache.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }
        }
        """
    )
  }

  @Test
  func `A shared object class without an access modifier produces a warning with a fix-it`() {
    assertExpansion(
      """
      @SharedObject
      class Cache: SharedObject {
      }
      """,
      expandedSource: """
        class Cache: SharedObject {

          nonisolated public override class var _jsName: String {
            "Cache"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Cache.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@SharedObject class 'Cache' should be public or open, so that the modules provider that autolinking generates in the app target can export it",
          line: 2,
          column: 1,
          severity: .warning,
          fixIts: [FixItSpec(message: "Make the class 'public'")]
        )
      ],
      fixedSource: """
        @SharedObject
        public class Cache: SharedObject {
        }
        """
    )
  }

  @Test
  func `The public fix-it replaces the access modifier of a private shared object class`() {
    assertExpansion(
      """
      @SharedObject
      private final class Cache: SharedObject {
      }
      """,
      expandedSource: """
        private final class Cache: SharedObject {

          nonisolated public override class var _jsName: String {
            "Cache"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Cache.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@SharedObject class 'Cache' should be public or open, so that the modules provider that autolinking generates in the app target can export it",
          line: 2,
          column: 1,
          severity: .warning,
          fixIts: [FixItSpec(message: "Make the class 'public'")]
        )
      ],
      fixedSource: """
        @SharedObject
        public final class Cache: SharedObject {
        }
        """
    )
  }

  @Test
  func `A shared object class declared in a function produces no warning`() {
    assertExpansion(
      """
      func makeCache() {
        @SharedObject
        final class Cache: SharedObject {
        }
      }
      """,
      expandedSource: """
        func makeCache() {
          final class Cache: SharedObject {

            nonisolated public override class var _jsName: String {
              "Cache"
            }

            nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
              Cache.self
            }

            nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
              super._jsClassType
            }

            @JavaScriptActor
            public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            }

            @JavaScriptActor
            public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            }
          }
        }
        """
    )
  }
  @Test
  func `Custom JS name overrides the class name`() {
    assertExpansion(
      """
      @SharedObject("MyCache")
      public final class Cache: SharedObject {
      }
      """,
      expandedSource: """
        public final class Cache: SharedObject {

          nonisolated public override class var _jsName: String {
            "MyCache"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Cache.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }
        }
        """
    )
  }

  @Test
  func `SharedRef subclass binds its @JS members and takes SharedRef arguments`() {
    assertExpansion(
      """
      @SharedObject
      public final class ImageRef: SharedRef<UIImage> {
        @JS
        init(image: SharedRef<UIImage>) {
          super.init(image.ref)
        }

        @JS
        func merge(_ other: SharedRef<UIImage>) -> SharedRef<UIImage> { self }
      }
      """,
      expandedSource: """
        public final class ImageRef: SharedRef<UIImage> {
          @JavaScriptActor
          init(image: SharedRef<UIImage>) {
            super.init(image.ref)
          }
          @JavaScriptActor
          func merge(_ other: SharedRef<UIImage>) -> SharedRef<UIImage> { self }

          nonisolated public override class var _jsName: String {
            "ImageRef"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            ImageRef.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            prototype.setProperty("merge") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: ImageRef.self)
              guard arguments.count == 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "merge", received: arguments.count, required: 1, maximum: 1))
              }
              let arg0 = try SharedRef<UIImage>.decode(arguments.borrowedValue(at: 0), in: runtime)
              let value = _self.merge(arg0)
              try SharedRef<UIImage>.encode(value, into: result, in: runtime)
            }
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _constructInstance(this: borrowing JavaScriptValue, arguments: borrowing JavaScriptValuesBuffer, in runtime: JavaScriptRuntime) throws -> (any AnyJavaScriptClass)? {
            guard arguments.count == 1 else {
              throw Exceptions.ArgumentsRangeMismatch((functionName: "ImageRef", received: arguments.count, required: 1, maximum: 1))
            }
            let arg0 = try SharedRef<UIImage>.decode(arguments.borrowedValue(at: 0), in: runtime)
            return ImageRef(image: arg0)
          }

          private func _assertTypesConformance() {
            func `init`(image _: (some JavaScriptDecodable & ~Copyable).Type) {
            }
            `init`(image: SharedRef<UIImage>.self)
            func merge(_: (some JavaScriptDecodable & ~Copyable).Type, returning _: (some JavaScriptEncodable & ~Copyable).Type) {
            }
            merge(SharedRef<UIImage>.self, returning: SharedRef<UIImage>.self)
          }
        }
        """
    )
  }

  @Test
  func `Indirect subclass expands without a diagnostic`() {
    // The macro can't see that `ImageRef` is a `SharedObject` subclass, so it leaves the superclass
    // to the compiler.
    assertExpansion(
      """
      @SharedObject
      public final class Thumbnail: ImageRef {
      }
      """,
      expandedSource: """
        public final class Thumbnail: ImageRef {

          nonisolated public override class var _jsName: String {
            "Thumbnail"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Thumbnail.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }
        }
        """
    )
  }

  @Test
  func `@Event members aren't stamped with @JavaScriptActor, with or without a dispatch option`() {
    assertExpansion(
      """
      @SharedObject
      public final class Player: SharedObject {
        @Event(.inline)
        var onTick: () -> Void

        @Event
        var onReady: () -> Void
      }
      """,
      expandedSource: """
        public final class Player: SharedObject {
          var onTick: () -> Void {
            get {
              return { [dispatcher = self._eventDispatcher] in
                dispatcher._dispatchInline("tick")
              }
            }
          }
          var onReady: () -> Void {
            get {
              return { [dispatcher = self._eventDispatcher] in
                dispatcher._dispatch("ready")
              }
            }
          }

          nonisolated public override class var _jsName: String {
            "Player"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Player.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }
        }
        """
    )
  }

  @Test
  func `Non-final class guards its constructor`() {
    assertExpansion(
      """
      @SharedObject
      public class ImageRef: SharedObject {
        @JS
        init(path: String) {}

        @JS
        var size: Int { 1 }
      }
      """,
      expandedSource: """
        public class ImageRef: SharedObject {
          @JavaScriptActor
          init(path: String) {}
          @JavaScriptActor
          var size: Int { 1 }

          nonisolated public override class var _jsName: String {
            "ImageRef"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            ImageRef.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            let sizeDescriptor = runtime.createObject()
            sizeDescriptor.setProperty("enumerable", value: true)
            sizeDescriptor.setProperty("get") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: ImageRef.self)
              try Int.encode(_self.size, into: result, in: runtime)
            }
            prototype.defineProperty("size", descriptor: sizeDescriptor)
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _constructInstance(this: borrowing JavaScriptValue, arguments: borrowing JavaScriptValuesBuffer, in runtime: JavaScriptRuntime) throws -> (any AnyJavaScriptClass)? {
            guard self == ImageRef.self else {
              return nil
            }
            guard arguments.count == 1 else {
              throw Exceptions.ArgumentsRangeMismatch((functionName: "ImageRef", received: arguments.count, required: 1, maximum: 1))
            }
            let arg0 = try String.decode(arguments.borrowedValue(at: 0), in: runtime)
            return ImageRef(path: arg0)
          }
        }
        """
    )
  }

  @Test
  func `Subclass of another shared object class binds only its own members`() {
    assertExpansion(
      """
      @SharedObject
      public final class Thumbnail: ImageRef {
        @JS
        var size: Int { 64 }

        @JS
        static func clearCache() {}
      }
      """,
      expandedSource: """
        public final class Thumbnail: ImageRef {
          @JavaScriptActor
          var size: Int { 64 }
          @JavaScriptActor
          static func clearCache() {}

          nonisolated public override class var _jsName: String {
            "Thumbnail"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Thumbnail.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            let sizeDescriptor = runtime.createObject()
            sizeDescriptor.setProperty("enumerable", value: true)
            sizeDescriptor.setProperty("get") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: Thumbnail.self)
              try Int.encode(_self.size, into: result, in: runtime)
            }
            prototype.defineProperty("size", descriptor: sizeDescriptor)
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            constructor.defineProperty("clearCache", descriptor: .init(configurable: true, enumerable: true, writable: true))
            constructor.setProperty("clearCache") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count == 0 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "clearCache", received: arguments.count, required: 0, maximum: 0))
              }
              Thumbnail.clearCache()
            }
          }
        }
        """
    )
  }

  @Test
  func `A generic class returns its type by its bare name, which keeps its generic arguments`() {
    assertExpansion(
      """
      @SharedObject
      public final class Box<Value>: SharedObject {
      }
      """,
      expandedSource: """
        public final class Box<Value>: SharedObject {

          nonisolated public override class var _jsName: String {
            "Box"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Box.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }
        }
        """
    )
  }

  @Test
  func `A nested class returns its type by its own name`() {
    assertExpansion(
      """
      public enum Images {
        @SharedObject
        public final class Thumbnail: SharedObject {
        }
      }
      """,
      expandedSource: """
        public enum Images {
          public final class Thumbnail: SharedObject {

            nonisolated public override class var _jsName: String {
              "Thumbnail"
            }

            nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
              Thumbnail.self
            }

            nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
              super._jsClassType
            }

            @JavaScriptActor
            public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            }

            @JavaScriptActor
            public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            }
          }
        }
        """
    )
  }

  @Test
  func `An open class makes its hooks open, so a subclass in another module can override them`() {
    assertExpansion(
      """
      @SharedObject
      open class Shape: SharedObject {
        @JS
        func area() -> Double { 0 }

        @JS
        static func unit() -> Shape { Shape() }
      }
      """,
      expandedSource: """
        open class Shape: SharedObject {
          @JavaScriptActor
          func area() -> Double { 0 }
          @JavaScriptActor
          static func unit() -> Shape { Shape() }

          nonisolated open override class var _jsName: String {
            "Shape"
          }

          nonisolated open override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Shape.self
          }

          nonisolated open override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          open override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            prototype.setProperty("area") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: Shape.self)
              guard arguments.count == 0 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "area", received: arguments.count, required: 0, maximum: 0))
              }
              let value = _self.area()
              try Double.encode(value, into: result, in: runtime)
            }
          }

          @JavaScriptActor
          open override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            constructor.setProperty("unit") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count == 0 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "unit", received: arguments.count, required: 0, maximum: 0))
              }
              let value = Shape.unit()
              try Shape.encode(value, into: result, in: runtime)
            }
          }

          private func _assertTypesConformance() {
            func unit(returning _: (some JavaScriptEncodable & ~Copyable).Type) {
            }
            unit(returning: Shape.self)
          }
        }
        """
    )
  }

  @Test
  func `Sync method binds via _decorateClass(prototype:), unwrapping the receiver from this`() {
    assertExpansion(
      """
      @SharedObject
      public final class Cache: SharedObject {
        @JS
        func get(_ key: String) -> String? { nil }
      }
      """,
      expandedSource: """
        public final class Cache: SharedObject {
          @JavaScriptActor
          func get(_ key: String) -> String? { nil }

          nonisolated public override class var _jsName: String {
            "Cache"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Cache.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            prototype.setProperty("get") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: Cache.self)
              guard arguments.count == 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "get", received: arguments.count, required: 1, maximum: 1))
              }
              let arg0 = try String.decode(arguments.borrowedValue(at: 0), in: runtime)
              let value = _self.get(arg0)
              try String?.encode(value, into: result, in: runtime)
            }
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }
        }
        """
    )
  }

  @Test
  func `Async method binds through the async setProperty overload`() {
    assertExpansion(
      """
      @SharedObject
      public final class Cache: SharedObject {
        @JS("loadAsync")
        func load() async throws {}
      }
      """,
      expandedSource: """
        public final class Cache: SharedObject {
          @JavaScriptActor
          func load() async throws {}

          nonisolated public override class var _jsName: String {
            "Cache"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Cache.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            prototype.setProperty("loadAsync") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, runtime: borrowing JavaScriptRuntime) in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: Cache.self)
              guard arguments.count == 0 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "loadAsync", received: arguments.count, required: 0, maximum: 0))
              }
              return { _ in
                try await _self.load()
                return .undefined()
              }
            }
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }
        }
        """
    )
  }

  @Test
  func `A non-primitive property routes through the dynamic converter and unwraps the receiver`() {
    assertExpansion(
      """
      @SharedObject
      public final class Cache: SharedObject {
        @JS
        var owner: SomeType!
      }
      """,
      expandedSource: """
        public final class Cache: SharedObject {
          @JavaScriptActor
          var owner: SomeType!

          nonisolated public override class var _jsName: String {
            "Cache"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Cache.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            let ownerDescriptor = runtime.createObject()
            ownerDescriptor.setProperty("enumerable", value: true)
            ownerDescriptor.setProperty("get") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: Cache.self)
              try SomeType?.encode(_self.owner, into: result, in: runtime)
            }
            ownerDescriptor.setProperty("set") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: Cache.self)
              guard arguments.count >= 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "owner", received: arguments.count, required: 1, maximum: 1))
              }
              _self.owner = try SomeType?.decode(arguments.borrowedValue(at: 0), in: runtime)
            }
            prototype.defineProperty("owner", descriptor: ownerDescriptor)
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          private func _assertTypesConformance() {
            func owner(_: (some JavaScriptDecodable & ~Copyable).Type, _: (some JavaScriptEncodable & ~Copyable).Type) {
            }
            owner(SomeType.self, SomeType.self)
          }
        }
        """
    )
  }

  @Test
  func `A primitive computed property binds a get-only accessor, unwrapping the receiver`() {
    assertExpansion(
      """
      @SharedObject
      public final class Cache: SharedObject {
        @JS
        var size: Int { 42 }
      }
      """,
      expandedSource: """
        public final class Cache: SharedObject {
          @JavaScriptActor
          var size: Int { 42 }

          nonisolated public override class var _jsName: String {
            "Cache"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Cache.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            let sizeDescriptor = runtime.createObject()
            sizeDescriptor.setProperty("enumerable", value: true)
            sizeDescriptor.setProperty("get") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: Cache.self)
              try Int.encode(_self.size, into: result, in: runtime)
            }
            prototype.defineProperty("size", descriptor: sizeDescriptor)
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }
        }
        """
    )
  }

  @Test
  func `@JS init binds a _constructInstance that builds the instance from JS arguments`() {
    assertExpansion(
      """
      @SharedObject
      public final class Cache: SharedObject {
        @JS
        init(name: String) {}
      }
      """,
      expandedSource: """
        public final class Cache: SharedObject {
          @JavaScriptActor
          init(name: String) {}

          nonisolated public override class var _jsName: String {
            "Cache"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Cache.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _constructInstance(this: borrowing JavaScriptValue, arguments: borrowing JavaScriptValuesBuffer, in runtime: JavaScriptRuntime) throws -> (any AnyJavaScriptClass)? {
            guard arguments.count == 1 else {
              throw Exceptions.ArgumentsRangeMismatch((functionName: "Cache", received: arguments.count, required: 1, maximum: 1))
            }
            let arg0 = try String.decode(arguments.borrowedValue(at: 0), in: runtime)
            return Cache(name: arg0)
          }
        }
        """
    )
  }

  @Test
  func `@JS init with an ownership specifier decodes the bare type`() {
    assertExpansion(
      """
      @SharedObject
      public final class Cache: SharedObject {
        @JS
        init(origin: borrowing Point) {}
      }
      """,
      expandedSource: """
        public final class Cache: SharedObject {
          @JavaScriptActor
          init(origin: borrowing Point) {}

          nonisolated public override class var _jsName: String {
            "Cache"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Cache.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _constructInstance(this: borrowing JavaScriptValue, arguments: borrowing JavaScriptValuesBuffer, in runtime: JavaScriptRuntime) throws -> (any AnyJavaScriptClass)? {
            guard arguments.count == 1 else {
              throw Exceptions.ArgumentsRangeMismatch((functionName: "Cache", received: arguments.count, required: 1, maximum: 1))
            }
            let arg0 = try Point.decode(arguments.borrowedValue(at: 0), in: runtime)
            return Cache(origin: arg0)
          }

          private func _assertTypesConformance() {
            func `init`(origin _: (some JavaScriptDecodable & ~Copyable).Type) {
            }
            `init`(origin: Point.self)
          }
        }
        """
    )
  }

  @Test
  func `@JS init with a free-form argument decodes through decodeAnyDictionary`() {
    assertExpansion(
      """
      @SharedObject
      public final class Cache: SharedObject {
        @JS
        init(config: [String: Any]) {}
      }
      """,
      expandedSource: """
        public final class Cache: SharedObject {
          @JavaScriptActor
          init(config: [String: Any]) {}

          nonisolated public override class var _jsName: String {
            "Cache"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Cache.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _constructInstance(this: borrowing JavaScriptValue, arguments: borrowing JavaScriptValuesBuffer, in runtime: JavaScriptRuntime) throws -> (any AnyJavaScriptClass)? {
            guard arguments.count == 1 else {
              throw Exceptions.ArgumentsRangeMismatch((functionName: "Cache", received: arguments.count, required: 1, maximum: 1))
            }
            let arg0 = try JavaScriptValue.decodeAnyDictionary(arguments.borrowedValue(at: 0), in: runtime)
            return Cache(config: arg0)
          }
        }
        """
    )
  }

  @Test
  func `@JS init that throws and has optional or defaulted trailing parameters emits try and arity dispatch`() {
    assertExpansion(
      """
      @SharedObject
      public final class Cache: SharedObject {
        @JS
        init(name: String, maxSize: Int = 100, in runtime: borrowing JavaScriptRuntime) throws {}
      }
      """,
      expandedSource: """
        public final class Cache: SharedObject {
          @JavaScriptActor
          init(name: String, maxSize: Int = 100, in runtime: borrowing JavaScriptRuntime) throws {}

          nonisolated public override class var _jsName: String {
            "Cache"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Cache.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _constructInstance(this: borrowing JavaScriptValue, arguments: borrowing JavaScriptValuesBuffer, in runtime: JavaScriptRuntime) throws -> (any AnyJavaScriptClass)? {
            guard arguments.count >= 1 && arguments.count <= 2 else {
              throw Exceptions.ArgumentsRangeMismatch((functionName: "Cache", received: arguments.count, required: 1, maximum: 2))
            }
            let arg0 = try String.decode(arguments.borrowedValue(at: 0), in: runtime)
            switch arguments.count {
            case 1:
              return try Cache(name: arg0, in: runtime)
            default:
              let arg1 = try Int.decode(arguments.borrowedValue(at: 1), in: runtime)
              return try Cache(name: arg0, maxSize: arg1, in: runtime)
            }
          }
        }
        """
    )
  }

  @Test
  func `Mixed members: init constructs, method and property decorate`() {
    assertExpansion(
      """
      @SharedObject
      public final class Cache: SharedObject {
        @JS
        init(name: String) {}

        @JS
        func get(_ key: String) -> String? { nil }

        @JS
        var size: Int { 42 }
      }
      """,
      expandedSource: """
        public final class Cache: SharedObject {
          @JavaScriptActor
          init(name: String) {}
          @JavaScriptActor
          func get(_ key: String) -> String? { nil }
          @JavaScriptActor
          var size: Int { 42 }

          nonisolated public override class var _jsName: String {
            "Cache"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Cache.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            prototype.setProperty("get") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: Cache.self)
              guard arguments.count == 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "get", received: arguments.count, required: 1, maximum: 1))
              }
              let arg0 = try String.decode(arguments.borrowedValue(at: 0), in: runtime)
              let value = _self.get(arg0)
              try String?.encode(value, into: result, in: runtime)
            }
            let sizeDescriptor = runtime.createObject()
            sizeDescriptor.setProperty("enumerable", value: true)
            sizeDescriptor.setProperty("get") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: Cache.self)
              try Int.encode(_self.size, into: result, in: runtime)
            }
            prototype.defineProperty("size", descriptor: sizeDescriptor)
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _constructInstance(this: borrowing JavaScriptValue, arguments: borrowing JavaScriptValuesBuffer, in runtime: JavaScriptRuntime) throws -> (any AnyJavaScriptClass)? {
            guard arguments.count == 1 else {
              throw Exceptions.ArgumentsRangeMismatch((functionName: "Cache", received: arguments.count, required: 1, maximum: 1))
            }
            let arg0 = try String.decode(arguments.borrowedValue(at: 0), in: runtime)
            return Cache(name: arg0)
          }
        }
        """
    )
  }

  @Test
  func `Static method binds via _decorateClass(constructor:), calling the type and ignoring this`() {
    assertExpansion(
      """
      @SharedObject
      public final class Cache: SharedObject {
        @JS
        static func open(_ path: String) -> Cache { Cache() }
      }
      """,
      expandedSource: """
        public final class Cache: SharedObject {
          @JavaScriptActor
          static func open(_ path: String) -> Cache { Cache() }

          nonisolated public override class var _jsName: String {
            "Cache"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Cache.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            constructor.setProperty("open") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count == 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "open", received: arguments.count, required: 1, maximum: 1))
              }
              let arg0 = try String.decode(arguments.borrowedValue(at: 0), in: runtime)
              let value = Cache.open(arg0)
              try Cache.encode(value, into: result, in: runtime)
            }
          }

          private func _assertTypesConformance() {
            func open(returning _: (some JavaScriptEncodable & ~Copyable).Type) {
            }
            open(returning: Cache.self)
          }
        }
        """
    )
  }

  @Test
  func `Static async method decodes synchronously and returns the async body`() {
    assertExpansion(
      """
      @SharedObject
      public final class Cache: SharedObject {
        @JS
        static func warmUp(_ path: String) async throws {}
      }
      """,
      expandedSource: """
        public final class Cache: SharedObject {
          @JavaScriptActor
          static func warmUp(_ path: String) async throws {}

          nonisolated public override class var _jsName: String {
            "Cache"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Cache.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            constructor.setProperty("warmUp") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count == 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "warmUp", received: arguments.count, required: 1, maximum: 1))
              }
              let arg0 = try String.decode(arguments.borrowedValue(at: 0), in: runtime)
              return { _ in
                try await Cache.warmUp(arg0)
                return .undefined()
              }
            }
          }
        }
        """
    )
  }

  @Test
  func `Static property binds a getter and setter onto the constructor, calling the type`() {
    assertExpansion(
      """
      @SharedObject
      public final class Cache: SharedObject {
        @JS
        static var shared: Int = 0
      }
      """,
      expandedSource: """
        public final class Cache: SharedObject {
          @JavaScriptActor
          static var shared: Int = 0

          nonisolated public override class var _jsName: String {
            "Cache"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Cache.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            let sharedDescriptor = runtime.createObject()
            sharedDescriptor.setProperty("enumerable", value: true)
            sharedDescriptor.setProperty("get") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              try Int.encode(Cache.shared, into: result, in: runtime)
            }
            sharedDescriptor.setProperty("set") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count >= 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "shared", received: arguments.count, required: 1, maximum: 1))
              }
              Cache.shared = try Int.decode(arguments.borrowedValue(at: 0), in: runtime)
            }
            constructor.defineProperty("shared", descriptor: sharedDescriptor)
          }
        }
        """
    )
  }

  @Test
  func `Static and instance members of the same name decorate different objects`() {
    assertExpansion(
      """
      @SharedObject
      public final class Cache: SharedObject {
        @JS
        func get(_ key: String) -> String? { nil }

        @JS
        static func get(_ key: String) -> String? { nil }
      }
      """,
      expandedSource: """
        public final class Cache: SharedObject {
          @JavaScriptActor
          func get(_ key: String) -> String? { nil }
          @JavaScriptActor
          static func get(_ key: String) -> String? { nil }

          nonisolated public override class var _jsName: String {
            "Cache"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Cache.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            prototype.setProperty("get") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: Cache.self)
              guard arguments.count == 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "get", received: arguments.count, required: 1, maximum: 1))
              }
              let arg0 = try String.decode(arguments.borrowedValue(at: 0), in: runtime)
              let value = _self.get(arg0)
              try String?.encode(value, into: result, in: runtime)
            }
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            constructor.setProperty("get") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count == 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "get", received: arguments.count, required: 1, maximum: 1))
              }
              let arg0 = try String.decode(arguments.borrowedValue(at: 0), in: runtime)
              let value = Cache.get(arg0)
              try String?.encode(value, into: result, in: runtime)
            }
          }
        }
        """
    )
  }

  @Test
  func `Instance members with the same JS name are an error, a static one is not`() {
    assertExpansion(
      """
      @SharedObject
      public final class Cache: SharedObject {
        @JS
        var size: Int { 0 }

        @JS("size")
        var count: Int { 0 }

        @JS
        static var size: Int { 0 }
      }
      """,
      expandedSource: """
        public final class Cache: SharedObject {
          @JavaScriptActor
          var size: Int { 0 }
          @JavaScriptActor
          var count: Int { 0 }
          @JavaScriptActor
          static var size: Int { 0 }

          nonisolated public override class var _jsName: String {
            "Cache"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Cache.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            let sizeDescriptor = runtime.createObject()
            sizeDescriptor.setProperty("enumerable", value: true)
            sizeDescriptor.setProperty("get") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: Cache.self)
              try Int.encode(_self.size, into: result, in: runtime)
            }
            prototype.defineProperty("size", descriptor: sizeDescriptor)
            let countDescriptor = runtime.createObject()
            countDescriptor.setProperty("enumerable", value: true)
            countDescriptor.setProperty("get") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: Cache.self)
              try Int.encode(_self.count, into: result, in: runtime)
            }
            prototype.defineProperty("size", descriptor: countDescriptor)
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            let sizeDescriptor = runtime.createObject()
            sizeDescriptor.setProperty("enumerable", value: true)
            sizeDescriptor.setProperty("get") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              try Int.encode(Cache.size, into: result, in: runtime)
            }
            constructor.defineProperty("size", descriptor: sizeDescriptor)
          }
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "The JavaScript name 'size' is already bound by an earlier @JS property. A JavaScript object holds one member per name, so JavaScript could reach only one of them. Give one of them another name with @JS(\"...\")",
          line: 7,
          column: 7,
          severity: .error,
          notes: [NoteSpec(message: "'size' is first bound here", line: 4, column: 7)]
        )
      ]
    )
  }

  @Test
  func `Trailing defaulted parameter branches the call through the unwrapped receiver`() {
    assertExpansion(
      """
      @SharedObject
      public final class Cache: SharedObject {
        @JS
        func resize(width: Int, height: Int = 100) -> Bool { true }
      }
      """,
      expandedSource: """
        public final class Cache: SharedObject {
          @JavaScriptActor
          func resize(width: Int, height: Int = 100) -> Bool { true }

          nonisolated public override class var _jsName: String {
            "Cache"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Cache.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            prototype.setProperty("resize") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: Cache.self)
              guard arguments.count >= 1 && arguments.count <= 2 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "resize", received: arguments.count, required: 1, maximum: 2))
              }
              let arg0 = try Int.decode(arguments.borrowedValue(at: 0), in: runtime)
              let value: Bool
              switch arguments.count {
              case 1:
                value = _self.resize(width: arg0)
              default:
                let arg1 = try Int.decode(arguments.borrowedValue(at: 1), in: runtime)
                value = _self.resize(width: arg0, height: arg1)
              }
              try Bool.encode(value, into: result, in: runtime)
            }
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }
        }
        """
    )
  }

  @Test
  func `Settable stored property binds a getter and setter through the unwrapped receiver`() {
    assertExpansion(
      """
      @SharedObject
      public final class Cache: SharedObject {
        @JS
        var name: String = ""
      }
      """,
      expandedSource: """
        public final class Cache: SharedObject {
          @JavaScriptActor
          var name: String = ""

          nonisolated public override class var _jsName: String {
            "Cache"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Cache.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            let nameDescriptor = runtime.createObject()
            nameDescriptor.setProperty("enumerable", value: true)
            nameDescriptor.setProperty("get") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: Cache.self)
              try String.encode(_self.name, into: result, in: runtime)
            }
            nameDescriptor.setProperty("set") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: Cache.self)
              guard arguments.count >= 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "name", received: arguments.count, required: 1, maximum: 1))
              }
              _self.name = try String.decode(arguments.borrowedValue(at: 0), in: runtime)
            }
            prototype.defineProperty("name", descriptor: nameDescriptor)
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }
        }
        """
    )
  }

  @Test
  func `Lazy property caches the value on the instance, not on the prototype`() {
    assertExpansion(
      """
      @SharedObject
      public final class Cache: SharedObject {
        @JS
        lazy var size: Int = computeSize()
      }
      """,
      expandedSource: """
        public final class Cache: SharedObject {
          @JavaScriptActor
          lazy var size: Int = computeSize()

          nonisolated public override class var _jsName: String {
            "Cache"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Cache.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            prototype.defineLazyProperty("size", options: [.enumerable]) { (this: borrowing JavaScriptBorrowedValue, runtime: borrowing JavaScriptRuntime) -> Int in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: Cache.self)
              return _self.size
            }
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }
        }
        """
    )
  }

  @Test
  func `Cached properties cache the value on the instance and on the constructor`() {
    assertExpansion(
      """
      @SharedObject
      public final class Cache: SharedObject {
        @JS(.cached)
        var size: Int { computeSize() }

        @JS(.cached)
        static var limit: Int { computeLimit() }
      }
      """,
      expandedSource: """
        public final class Cache: SharedObject {
          @JavaScriptActor
          var size: Int { computeSize() }
          @JavaScriptActor
          static var limit: Int { computeLimit() }

          nonisolated public override class var _jsName: String {
            "Cache"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Cache.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            prototype.defineLazyProperty("size", options: [.enumerable]) { (this: borrowing JavaScriptBorrowedValue, runtime: borrowing JavaScriptRuntime) -> Int in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: Cache.self)
              return _self.size
            }
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            constructor.defineLazyProperty("limit", options: [.enumerable]) { (this: borrowing JavaScriptBorrowedValue, runtime: borrowing JavaScriptRuntime) -> Int in
              Cache.limit
            }
          }
        }
        """
    )
  }

  @Test
  func `Cached tuple property encodes the tuple in the factory`() {
    assertExpansion(
      """
      @SharedObject
      public final class Canvas: SharedObject {
        @JS(.cached)
        var origin: (x: Int, y: Int) { (0, 0) }
      }
      """,
      expandedSource: """
        public final class Canvas: SharedObject {
          @JavaScriptActor
          var origin: (x: Int, y: Int) { (0, 0) }

          nonisolated public override class var _jsName: String {
            "Canvas"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Canvas.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            prototype.defineLazyProperty("origin", options: [.enumerable]) { (this: borrowing JavaScriptBorrowedValue, runtime: borrowing JavaScriptRuntime) -> JavaScriptValue in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: Canvas.self)
              return try JavaScriptValue.encoding(in: runtime) { slot in
                try JavaScriptValue.encodeTuple(_self.origin as (Int, Int), labels: ["x", "y"], into: slot, in: runtime)
              }
            }
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }
        }
        """
    )
  }

  @Test
  func `No-argument void method calls through and returns undefined`() {
    assertExpansion(
      """
      @SharedObject
      public final class Cache: SharedObject {
        @JS
        func clear() {}
      }
      """,
      expandedSource: """
        public final class Cache: SharedObject {
          @JavaScriptActor
          func clear() {}

          nonisolated public override class var _jsName: String {
            "Cache"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Cache.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            prototype.setProperty("clear") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: Cache.self)
              guard arguments.count == 0 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "clear", received: arguments.count, required: 0, maximum: 0))
              }
              _self.clear()
            }
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }
        }
        """
    )
  }

  @Test
  func `No-argument init constructs without an arity guard body`() {
    assertExpansion(
      """
      @SharedObject
      public final class Cache: SharedObject {
        @JS
        init() {}
      }
      """,
      expandedSource: """
        public final class Cache: SharedObject {
          @JavaScriptActor
          init() {}

          nonisolated public override class var _jsName: String {
            "Cache"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Cache.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _constructInstance(this: borrowing JavaScriptValue, arguments: borrowing JavaScriptValuesBuffer, in runtime: JavaScriptRuntime) throws -> (any AnyJavaScriptClass)? {
            guard arguments.count == 0 else {
              throw Exceptions.ArgumentsRangeMismatch((functionName: "Cache", received: arguments.count, required: 0, maximum: 0))
            }
            return Cache()
          }
        }
        """
    )
  }

  @Test
  func `Non-primitive constructor argument gets a conformance assertion and decodes through its type`() {
    assertExpansion(
      """
      @SharedObject
      public final class Cache: SharedObject {
        @JS
        init(config: MyRecord) {}
      }
      """,
      expandedSource: """
        public final class Cache: SharedObject {
          @JavaScriptActor
          init(config: MyRecord) {}

          nonisolated public override class var _jsName: String {
            "Cache"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Cache.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _constructInstance(this: borrowing JavaScriptValue, arguments: borrowing JavaScriptValuesBuffer, in runtime: JavaScriptRuntime) throws -> (any AnyJavaScriptClass)? {
            guard arguments.count == 1 else {
              throw Exceptions.ArgumentsRangeMismatch((functionName: "Cache", received: arguments.count, required: 1, maximum: 1))
            }
            let arg0 = try MyRecord.decode(arguments.borrowedValue(at: 0), in: runtime)
            return Cache(config: arg0)
          }

          private func _assertTypesConformance() {
            func `init`(config _: (some JavaScriptDecodable & ~Copyable).Type) {
            }
            `init`(config: MyRecord.self)
          }
        }
        """
    )
  }

  @Test
  func `Implicitly-unwrapped constructor argument normalizes to optional in the cast expression`() {
    assertExpansion(
      """
      @SharedObject
      public final class Cache: SharedObject {
        @JS
        init(config: MyRecord!) {}
      }
      """,
      expandedSource: """
        public final class Cache: SharedObject {
          @JavaScriptActor
          init(config: MyRecord!) {}

          nonisolated public override class var _jsName: String {
            "Cache"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Cache.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _constructInstance(this: borrowing JavaScriptValue, arguments: borrowing JavaScriptValuesBuffer, in runtime: JavaScriptRuntime) throws -> (any AnyJavaScriptClass)? {
            guard arguments.count >= 0 && arguments.count <= 1 else {
              throw Exceptions.ArgumentsRangeMismatch((functionName: "Cache", received: arguments.count, required: 0, maximum: 1))
            }
            switch arguments.count {
            case 0:
              return Cache(config: nil)
            default:
              let arg0 = try MyRecord?.decode(arguments.borrowedValue(at: 0), in: runtime)
              return Cache(config: arg0)
            }
          }

          private func _assertTypesConformance() {
            func `init`(config _: (some JavaScriptDecodable & ~Copyable).Type) {
            }
            `init`(config: MyRecord.self)
          }
        }
        """
    )
  }

  @Test
  func `Implicitly-unwrapped method argument and return normalize to optional through the receiver`() {
    assertExpansion(
      """
      @SharedObject
      public final class Cache: SharedObject {
        @JS
        func resolve(_ input: MyRecord!) -> MyRecord! { input }
      }
      """,
      expandedSource: """
        public final class Cache: SharedObject {
          @JavaScriptActor
          func resolve(_ input: MyRecord!) -> MyRecord! { input }

          nonisolated public override class var _jsName: String {
            "Cache"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Cache.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            prototype.setProperty("resolve") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: Cache.self)
              guard arguments.count >= 0 && arguments.count <= 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "resolve", received: arguments.count, required: 0, maximum: 1))
              }
              let value: MyRecord?
              switch arguments.count {
              case 0:
                value = _self.resolve(nil)
              default:
                let arg0 = try MyRecord?.decode(arguments.borrowedValue(at: 0), in: runtime)
                value = _self.resolve(arg0)
              }
              try MyRecord?.encode(value, into: result, in: runtime)
            }
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          private func _assertTypesConformance() {
            func resolve(_: (some JavaScriptDecodable & ~Copyable).Type, returning _: (some JavaScriptEncodable & ~Copyable).Type) {
            }
            resolve(MyRecord.self, returning: MyRecord.self)
          }
        }
        """
    )
  }

  @Test
  func `Escaped class name registers the bare JS class name`() {
    assertExpansion(
      """
      @SharedObject
      public final class `Type`: SharedObject {
        @JS
        func `default`() {}
      }
      """,
      expandedSource: """
        public final class `Type`: SharedObject {
          @JavaScriptActor
          func `default`() {}

          nonisolated public override class var _jsName: String {
            "Type"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            `Type`.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            prototype.setProperty("default") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: `Type`.self)
              guard arguments.count == 0 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "default", received: arguments.count, required: 0, maximum: 0))
              }
              _self.`default`()
            }
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }
        }
        """
    )
  }

  @Test
  func `Tuple type aliases in the shared object body resolve in @JS members`() {
    assertExpansion(
      """
      @SharedObject
      public final class Canvas: SharedObject {
        typealias Size = (width: Double, height: Double)

        @JS
        var size: Size = (0, 0)
      }
      """,
      expandedSource: """
        public final class Canvas: SharedObject {
          typealias Size = (width: Double, height: Double)
          @JavaScriptActor
          var size: Size = (0, 0)

          nonisolated public override class var _jsName: String {
            "Canvas"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Canvas.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            let sizeDescriptor = runtime.createObject()
            sizeDescriptor.setProperty("enumerable", value: true)
            sizeDescriptor.setProperty("get") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: Canvas.self)
              try JavaScriptValue.encodeTuple(_self.size as (Double, Double), labels: ["width", "height"], into: result, in: runtime)
            }
            sizeDescriptor.setProperty("set") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: Canvas.self)
              guard arguments.count >= 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "size", received: arguments.count, required: 1, maximum: 1))
              }
              _self.size = try JavaScriptValue.decodeTuple(arguments.borrowedValue(at: 0), labels: ["width", "height"], as: Double.self, Double.self, in: runtime)
            }
            prototype.defineProperty("size", descriptor: sizeDescriptor)
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }
        }
        """
    )
  }
}

@Suite("@ExpoModule classes: argument")
struct ExpoModuleClassesTests {
  @Test
  func `classes: list emits _classTypes`() {
    assertExpansion(
      """
      @ExpoModule(classes: [Cache.self, UserSession.self])
      public final class MyModule: Module {
      }
      """,
      expandedSource: """
        public final class MyModule: Module {

          nonisolated public static let _jsName = "MyModule"

          nonisolated public static var _classTypes: [any AnyJavaScriptClass.Type] {
            [Cache.self as any AnyJavaScriptClass.Type, UserSession.self as any AnyJavaScriptClass.Type]
          }
        }
        """
    )
  }

  @Test
  func `@JS(.concurrent) swaps the @JavaScriptActor stamp for @concurrent`() {
    assertExpansion(
      """
      @SharedObject
      public final class Cache: SharedObject {
        @JS(.concurrent)
        func fetch() async -> Int { 1 }
      }
      """,
      expandedSource: """
        public final class Cache: SharedObject {
          @concurrent
          func fetch() async -> Int { 1 }

          nonisolated public override class var _jsName: String {
            "Cache"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Cache.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            prototype.setProperty("fetch") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, runtime: borrowing JavaScriptRuntime) in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: Cache.self)
              guard arguments.count == 0 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "fetch", received: arguments.count, required: 0, maximum: 0))
              }
              return { runtime in
                let result = await _self.fetch()
                return try await runtime.execute {
                  return try Int.encode(result, in: runtime)
                }
              }
            }
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }
        }
        """
    )
  }

  @Test
  func `@JS(.withAsync) variants call an instance method on the unwrapped receiver and a static one on the type`() {
    assertExpansion(
      """
      @SharedObject
      public final class Document: SharedObject {
        @JS("readSync", .withAsync("read"))
        func read(_ count: Int) throws -> String { "" }

        @JS(.withAsync("existsAsync"))
        static func exists(_ path: String) -> Bool { true }
      }
      """,
      expandedSource: """
        public final class Document: SharedObject {
          func read(_ count: Int) throws -> String { "" }
          static func exists(_ path: String) -> Bool { true }

          nonisolated public override class var _jsName: String {
            "Document"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Document.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            prototype.setProperty("readSync") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: Document.self)
              guard arguments.count == 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "readSync", received: arguments.count, required: 1, maximum: 1))
              }
              let arg0 = try Int.decode(arguments.borrowedValue(at: 0), in: runtime)
              let value = try _self.read(arg0)
              try String.encode(value, into: result, in: runtime)
            }
            prototype.setProperty("read") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, runtime: borrowing JavaScriptRuntime) in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: Document.self)
              guard arguments.count == 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "read", received: arguments.count, required: 1, maximum: 1))
              }
              let arg0 = try Int.decode(arguments.borrowedValue(at: 0), in: runtime)
              return { runtime in
                let result = try await { @concurrent () async throws -> String in
                  try _self.read(arg0)
                }()
                return try await runtime.execute {
                  return try String.encode(result, in: runtime)
                }
              }
            }
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            constructor.setProperty("exists") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count == 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "exists", received: arguments.count, required: 1, maximum: 1))
              }
              let arg0 = try String.decode(arguments.borrowedValue(at: 0), in: runtime)
              let value = Document.exists(arg0)
              try Bool.encode(value, into: result, in: runtime)
            }
            constructor.setProperty("existsAsync") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count == 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "existsAsync", received: arguments.count, required: 1, maximum: 1))
              }
              let arg0 = try String.decode(arguments.borrowedValue(at: 0), in: runtime)
              return { runtime in
                let result = await { @concurrent () async -> Bool in
                  Document.exists(arg0)
                }()
                return try await runtime.execute {
                  return try Bool.encode(result, in: runtime)
                }
              }
            }
          }
        }
        """
    )
  }

  @Test
  func `classes: combines with custom module name and exposed members`() {
    assertExpansion(
      """
      @ExpoModule("CustomName", classes: [Cache.self])
      public final class MyModule: Module {
        @JS
        func ping() -> String { "pong" }
      }
      """,
      expandedSource: """
        public final class MyModule: Module {
          @JavaScriptActor
          func ping() -> String { "pong" }

          nonisolated public static let _jsName = "CustomName"

          nonisolated public static var _classTypes: [any AnyJavaScriptClass.Type] {
            [Cache.self as any AnyJavaScriptClass.Type]
          }

          @JavaScriptActor
          public func _decorateModule(object: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            object.setProperty("ping") { [self] (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count == 0 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "ping", received: arguments.count, required: 0, maximum: 0))
              }
              let value = self.ping()
              try String.encode(value, into: result, in: runtime)
            }
          }
        }
        """
    )
  }

  @Test
  func `An event renamed to another event's JS name is a warning on the later one`() {
    assertExpansion(
      """
      @SharedObject
      public final class Player: SharedObject {
        @Event
        var onStatusChange: () -> Void
        @Event("statusChange")
        var onChange: () -> Void
      }
      """,
      expandedSource: """
        public final class Player: SharedObject {
          var onStatusChange: () -> Void {
            get {
              return { [dispatcher = self._eventDispatcher] in
                dispatcher._dispatch("statusChange")
              }
            }
          }
          var onChange: () -> Void {
            get {
              return { [dispatcher = self._eventDispatcher] in
                dispatcher._dispatch("statusChange")
              }
            }
          }

          nonisolated public override class var _jsName: String {
            "Player"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Player.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "The event name 'statusChange' is already used by the earlier @Event 'onStatusChange'. Both properties emit the same event, so a JavaScript listener can't tell them apart. Give one of them another name with @Event(\"...\")",
          line: 6,
          column: 7,
          severity: .warning,
          notes: [NoteSpec(message: "'statusChange' is first used here", line: 4, column: 7)]
        )
      ]
    )
  }

  @Test
  func `A class without a superclass is an error with a fix-it that inherits from SharedObject`() {
    assertExpansion(
      """
      @SharedObject
      public final class Cache {
        @JS
        func clear() {}
      }
      """,
      expandedSource: """
        public final class Cache {
          @JavaScriptActor
          func clear() {}
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@SharedObject class 'Cache' must inherit from 'SharedObject', directly or through another class such as 'SharedRef'. Add ': SharedObject' to the class declaration",
          line: 2,
          column: 20,
          fixIts: [FixItSpec(message: "Inherit from 'SharedObject'")]
        )
      ],
      fixedSource: """
        @SharedObject
        public final class Cache: SharedObject {
          @JS
          func clear() {}
        }
        """
    )
  }

  @Test
  func `Generic @SharedObject class without inheritance clause keeps spacing in fix-it`() {
    assertExpansion(
      """
      @SharedObject
      public final class Box<T> where T: Sendable {
      }
      """,
      expandedSource: """
        public final class Box<T> where T: Sendable {
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@SharedObject class 'Box' must inherit from 'SharedObject', directly or through another class such as 'SharedRef'. Add ': SharedObject' to the class declaration",
          line: 2,
          column: 20,
          fixIts: [FixItSpec(message: "Inherit from 'SharedObject'")]
        )
      ],
      fixedSource: """
        @SharedObject
        public final class Box<T>: SharedObject where T: Sendable {
        }
        """
    )
  }

  @Test
  func `An async @JS property getter on a @SharedObject is diagnosed and left unbound`() {
    assertExpansion(
      """
      @SharedObject
      public final class Cache: SharedObject {
        @JS
        var size: Int {
          get async { 0 }
        }
      }
      """,
      expandedSource: """
        public final class Cache: SharedObject {
          @JavaScriptActor
          var size: Int {
            get async { 0 }
          }

          nonisolated public override class var _jsName: String {
            "Cache"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Cache.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "A @JS property getter can't be 'async': JavaScript property access runs synchronously. Expose an async @JS function instead",
          line: 6,
          column: 9,
          severity: .error
        )
      ]
    )
  }

  @Test
  func `Members named constructor on the prototype or prototype on the constructor are errors`() {
    assertExpansion(
      """
      @SharedObject
      public final class Player: SharedObject {
        @JS("constructor")
        func make() {}

        @JS
        static var prototype: Int { 0 }

        @JS
        static func constructor() {}
      }
      """,
      expandedSource: """
        public final class Player: SharedObject {
          @JavaScriptActor
          func make() {}
          @JavaScriptActor
          static var prototype: Int { 0 }
          @JavaScriptActor
          static func constructor() {}

          nonisolated public override class var _jsName: String {
            "Player"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Player.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            prototype.setProperty("constructor") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: Player.self)
              guard arguments.count == 0 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "constructor", received: arguments.count, required: 0, maximum: 0))
              }
              _self.make()
            }
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            constructor.setProperty("constructor") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count == 0 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "constructor", received: arguments.count, required: 0, maximum: 0))
              }
              Player.constructor()
            }
            let prototypeDescriptor = runtime.createObject()
            prototypeDescriptor.setProperty("enumerable", value: true)
            prototypeDescriptor.setProperty("get") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              try Int.encode(Player.prototype, into: result, in: runtime)
            }
            constructor.defineProperty("prototype", descriptor: prototypeDescriptor)
          }
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "The JavaScript name 'constructor' can't be bound: a member named 'constructor' replaces the prototype's reference to the class. Give the @JS function another name with @JS(\"...\")",
          line: 4,
          column: 8,
          severity: .error
        ),
        DiagnosticSpec(
          message:
            "The JavaScript name 'prototype' can't be bound: a static member named 'prototype' replaces the prototype that holds the instance members. Give the @JS property another name with @JS(\"...\")",
          line: 7,
          column: 14,
          severity: .error
        ),
      ]
    )
  }

  @Test
  func `Static functions named name, length, arguments, and caller redefine the constructor property before binding`() {
    assertExpansion(
      """
      @SharedObject
      public final class Metric: SharedObject {
        @JS
        static func name() -> String { "metric" }

        @JS
        static func length() -> Int { 1 }

        @JS
        static func arguments() -> [String] { [] }

        @JS
        static func caller() -> String { "" }
      }
      """,
      expandedSource: """
        public final class Metric: SharedObject {
          @JavaScriptActor
          static func name() -> String { "metric" }
          @JavaScriptActor
          static func length() -> Int { 1 }
          @JavaScriptActor
          static func arguments() -> [String] { [] }
          @JavaScriptActor
          static func caller() -> String { "" }

          nonisolated public override class var _jsName: String {
            "Metric"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Metric.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            constructor.defineProperty("name", descriptor: .init(configurable: true, enumerable: true, writable: true))
            constructor.setProperty("name") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count == 0 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "name", received: arguments.count, required: 0, maximum: 0))
              }
              let value = Metric.name()
              try String.encode(value, into: result, in: runtime)
            }
            constructor.defineProperty("length", descriptor: .init(configurable: true, enumerable: true, writable: true))
            constructor.setProperty("length") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count == 0 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "length", received: arguments.count, required: 0, maximum: 0))
              }
              let value = Metric.length()
              try Int.encode(value, into: result, in: runtime)
            }
            constructor.defineProperty("arguments", descriptor: .init(configurable: true, enumerable: true, writable: true))
            constructor.setProperty("arguments") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count == 0 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "arguments", received: arguments.count, required: 0, maximum: 0))
              }
              let value = Metric.arguments()
              try [String].encode(value, into: result, in: runtime)
            }
            constructor.defineProperty("caller", descriptor: .init(configurable: true, enumerable: true, writable: true))
            constructor.setProperty("caller") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count == 0 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "caller", received: arguments.count, required: 0, maximum: 0))
              }
              let value = Metric.caller()
              try String.encode(value, into: result, in: runtime)
            }
          }
        }
        """
    )
  }

  @Test
  func `Custom JS name on a @JS initializer is diagnosed`() {
    assertExpansion(
      """
      @SharedObject
      public final class Cache: SharedObject {
        @JS("create")
        init() {}
      }
      """,
      expandedSource: """
        public final class Cache: SharedObject {
          @JavaScriptActor
          init() {}

          nonisolated public override class var _jsName: String {
            "Cache"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Cache.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _constructInstance(this: borrowing JavaScriptValue, arguments: borrowing JavaScriptValuesBuffer, in runtime: JavaScriptRuntime) throws -> (any AnyJavaScriptClass)? {
            guard arguments.count == 0 else {
              throw Exceptions.ArgumentsRangeMismatch((functionName: "Cache", received: arguments.count, required: 0, maximum: 0))
            }
            return Cache()
          }
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "A @JS initializer can't have a custom JavaScript name: JavaScript constructs an instance with 'new', using the class's name. Rename the class with @SharedObject(\"...\") or @JSClass(\"...\") instead",
          line: 3,
          column: 7,
          severity: .error
        )
      ]
    )
  }

  @Test
  func `Duplicate @JS init diagnostic keeps its original line when tuple typealiases exist`() {
    assertExpansion(
      """
      @SharedObject
      public final class Canvas: SharedObject {
        typealias Pair = (Int, Int)

        @JS
        init(size: Pair) {}

        @JS
        init(other: Int) {}
      }
      """,
      expandedSource: """
        public final class Canvas: SharedObject {
          typealias Pair = (Int, Int)
          @JavaScriptActor
          init(size: Pair) {}
          @JavaScriptActor
          init(other: Int) {}

          nonisolated public override class var _jsName: String {
            "Canvas"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Canvas.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _constructInstance(this: borrowing JavaScriptValue, arguments: borrowing JavaScriptValuesBuffer, in runtime: JavaScriptRuntime) throws -> (any AnyJavaScriptClass)? {
            guard arguments.count == 1 else {
              throw Exceptions.ArgumentsRangeMismatch((functionName: "Canvas", received: arguments.count, required: 1, maximum: 1))
            }
            let arg0 = try JavaScriptValue.decodeTuple(arguments.borrowedValue(at: 0), as: Int.self, Int.self, in: runtime)
            return Canvas(size: arg0)
          }
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@SharedObject classes can have at most one @JS initializer: JavaScript classes have a single constructor",
          line: 8,
          column: 3,
          severity: .error
        )
      ]
    )
  }

  @Test
  func `@MainActor @SharedObject binds main-actor functions as promises and stamps @JavaScriptActor on properties`() {
    assertExpansion(
      """
      @MainActor
      @SharedObject
      public final class MainController: SharedObject {
        @JS var note: String = ""
        @JS let kind = "field"
        @JS func focus() {}
        @JS func currentTitle() -> String { kind }
        @JS func setSelection(_ range: Selection) -> Selection { range }
        @JS nonisolated func ping() -> String { "pong" }
        @JS @JavaScriptActor func info(in runtime: borrowing JavaScriptRuntime) -> String { kind }
        @JS(.concurrent) func work() async -> Int { 1 }
        @JS static func sharedTag() -> String { "tag" }
      }
      """,
      expandedSource: """
        @MainActor
        public final class MainController: SharedObject {
          @JavaScriptActor var note: String = ""
          @JavaScriptActor let kind = "field"
          func focus() {}
          func currentTitle() -> String { kind }
          func setSelection(_ range: Selection) -> Selection { range }
          nonisolated func ping() -> String { "pong" }
          @JavaScriptActor func info(in runtime: borrowing JavaScriptRuntime) -> String { kind }
          @concurrent func work() async -> Int { 1 }
          static func sharedTag() -> String { "tag" }

          nonisolated public override class var _jsName: String {
            "MainController"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            MainController.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            prototype.setProperty("focus") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, runtime: borrowing JavaScriptRuntime) in
              let _receiver = try SharedObject.reference(from: this.asObject(in: runtime), in: runtime, as: MainController.self)
              guard arguments.count == 0 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "focus", received: arguments.count, required: 0, maximum: 0))
              }
              return { _ in
                try await _receiver.call { _self in
                  _self.focus()
                }
                return .undefined()
              }
            }
            prototype.setProperty("currentTitle") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, runtime: borrowing JavaScriptRuntime) in
              let _receiver = try SharedObject.reference(from: this.asObject(in: runtime), in: runtime, as: MainController.self)
              guard arguments.count == 0 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "currentTitle", received: arguments.count, required: 0, maximum: 0))
              }
              return { runtime in
                let result = try await _receiver.call { _self in
                  _self.currentTitle()
                }
                return try await runtime.execute {
                  return try String.encode(result, in: runtime)
                }
              }
            }
            prototype.setProperty("setSelection") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, runtime: borrowing JavaScriptRuntime) in
              let _receiver = try SharedObject.reference(from: this.asObject(in: runtime), in: runtime, as: MainController.self)
              guard arguments.count == 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "setSelection", received: arguments.count, required: 1, maximum: 1))
              }
              let arg0 = try Selection.decode(arguments.borrowedValue(at: 0), in: runtime)
              return { runtime in
                let result = try await _receiver.call { _self in
                  _self.setSelection(arg0)
                }
                return try await runtime.execute {
                  return try Selection.encode(result, in: runtime)
                }
              }
            }
            prototype.setProperty("ping") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: MainController.self)
              guard arguments.count == 0 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "ping", received: arguments.count, required: 0, maximum: 0))
              }
              let value = _self.ping()
              try String.encode(value, into: result, in: runtime)
            }
            prototype.setProperty("info") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: MainController.self)
              guard arguments.count == 0 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "info", received: arguments.count, required: 0, maximum: 0))
              }
              let value = _self.info(in: runtime)
              try String.encode(value, into: result, in: runtime)
            }
            prototype.setProperty("work") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, runtime: borrowing JavaScriptRuntime) in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: MainController.self)
              guard arguments.count == 0 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "work", received: arguments.count, required: 0, maximum: 0))
              }
              return { runtime in
                let result = await _self.work()
                return try await runtime.execute {
                  return try Int.encode(result, in: runtime)
                }
              }
            }
            let noteDescriptor = runtime.createObject()
            noteDescriptor.setProperty("enumerable", value: true)
            noteDescriptor.setProperty("get") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: MainController.self)
              try String.encode(_self.note, into: result, in: runtime)
            }
            noteDescriptor.setProperty("set") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: MainController.self)
              guard arguments.count >= 1 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "note", received: arguments.count, required: 1, maximum: 1))
              }
              _self.note = try String.decode(arguments.borrowedValue(at: 0), in: runtime)
            }
            prototype.defineProperty("note", descriptor: noteDescriptor)
            let kindDescriptor = runtime.createObject()
            kindDescriptor.setProperty("enumerable", value: true)
            kindDescriptor.setProperty("get") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: MainController.self)
              try String.encode(_self.kind, into: result, in: runtime)
            }
            prototype.defineProperty("kind", descriptor: kindDescriptor)
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            constructor.setProperty("sharedTag") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, runtime: borrowing JavaScriptRuntime) in
              guard arguments.count == 0 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "sharedTag", received: arguments.count, required: 0, maximum: 0))
              }
              return { runtime in
                let result = await MainController.sharedTag()
                return try await runtime.execute {
                  return try String.encode(result, in: runtime)
                }
              }
            }
          }

          private func _assertTypesConformance() {
            func setSelection(_: (some JavaScriptDecodable & Sendable & ~Copyable).Type, returning _: (some JavaScriptEncodable & Sendable & ~Copyable).Type) {
            }
            setSelection(Selection.self, returning: Selection.self)
          }
        }
        """
    )
  }

  @Test
  func `@SharedObject subclass of ViewState without @MainActor gets an error with a fix-it`() {
    assertExpansion(
      """
      @SharedObject
      public final class TextFieldState: ViewState<TextFieldProps> {
        @JS func focus() {}
      }
      """,
      expandedSource: """
        public final class TextFieldState: ViewState<TextFieldProps> {
          func focus() {}
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@SharedObject class 'TextFieldState' inherits from 'ViewState', which is isolated to '@MainActor'. Add '@MainActor' to the class declaration so the macro binds its @JS functions on the main actor",
          line: 2,
          column: 20,
          severity: .error,
          fixIts: [FixItSpec(message: "Add '@MainActor'")]
        )
      ],
      fixedSource: """
        @MainActor
        @SharedObject
        public final class TextFieldState: ViewState<TextFieldProps> {
          @JS func focus() {}
        }
        """
    )

    // An unrelated non-generic protocol or type named `ViewState` does not trigger the ViewState rule.
    assertExpansion(
      """
      @SharedObject
      public final class CustomObject: SharedObject, ViewState {
        @JS func ping() -> String { "pong" }
      }
      """,
      expandedSource: """
        public final class CustomObject: SharedObject, ViewState {
          @JavaScriptActor func ping() -> String { "pong" }

          nonisolated public override class var _jsName: String {
            "CustomObject"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            CustomObject.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            prototype.setProperty("ping") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, result: borrowing JavaScriptValue.Slot, runtime: borrowing JavaScriptRuntime) in
              let _self = try SharedObject.native(from: this.asObject(in: runtime), in: runtime, as: CustomObject.self)
              guard arguments.count == 0 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "ping", received: arguments.count, required: 0, maximum: 0))
              }
              let value = _self.ping()
              try String.encode(value, into: result, in: runtime)
            }
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }
        }
        """
    )
  }

  @Test
  func `ViewState subclass diagnoses @JS init, static @JS members, and @Event`() {
    assertExpansion(
      """
      @MainActor
      @SharedObject
      public final class TextFieldState: ViewState<TextFieldProps> {
        @JS
        nonisolated init(note: String) {}
        @JS static func sharedTag() -> String { "tag" }
        @JS static var count: Int { 0 }
        @Event var onChange: (String) -> Void
      }
      """,
      expandedSource: """
        @MainActor
        public final class TextFieldState: ViewState<TextFieldProps> {
          nonisolated init(note: String) {}
          static func sharedTag() -> String { "tag" }
          @JavaScriptActor static var count: Int { 0 }
          var onChange: (String) -> Void

          nonisolated public override class var _jsName: String {
            "TextFieldState"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            TextFieldState.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "@JS on an initializer of a 'ViewState' subclass isn't bound to JavaScript: React creates the view's state with 'init()' when the view mounts, so JavaScript doesn't construct it. Remove @JS",
          line: 4,
          column: 3,
          severity: .error,
          fixIts: [FixItSpec(message: "Remove '@JS'")]
        ),
        DiagnosticSpec(
          message:
            "A @JS member of a 'ViewState' subclass can't be 'static' or 'class': a SwiftUI view binds only the instance members of its state onto the view ref. Make it an instance member, or move it to the module",
          line: 6,
          column: 3,
          severity: .error
        ),
        DiagnosticSpec(
          message:
            "A @JS member of a 'ViewState' subclass can't be 'static' or 'class': a SwiftUI view binds only the instance members of its state onto the view ref. Make it an instance member, or move it to the module",
          line: 7,
          column: 3,
          severity: .error
        ),
        DiagnosticSpec(
          message:
            "@Event can't be used in a 'ViewState' subclass: a SwiftUI view ref doesn't inherit SharedObject's event methods. Declare view events as function-typed properties on the @ViewProps struct instead",
          line: 8,
          column: 3,
          severity: .error
        ),
      ]
    )
  }

  @Test
  func `ViewState subclass rejects static #script, async init, and static JSI members without secondary diagnostics`() {
    assertExpansion(
      """
      @MainActor
      @SharedObject
      public final class TextFieldState: ViewState<TextFieldProps> {
        @JS static func helper() -> Int { #script("return 1;") }
        @JS init() async {}
        @JS static func bad(_ o: JavaScriptObject) {}
        @JS static func badRuntime(in runtime: borrowing JavaScriptRuntime) {}
      }
      """,
      expandedSource: """
        @MainActor
        public final class TextFieldState: ViewState<TextFieldProps> {
          @available(*, unavailable, message: "'helper()' is implemented in JavaScript") static func helper() -> Int { fatalError("'helper()' is implemented in JavaScript") }
          init() async {}
          static func bad(_ o: JavaScriptObject) {}
          static func badRuntime(in runtime: borrowing JavaScriptRuntime) {}

          nonisolated public override class var _jsName: String {
            "TextFieldState"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            TextFieldState.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "A @JS member of a 'ViewState' subclass can't be 'static' or 'class': a SwiftUI view binds only the instance members of its state onto the view ref. Make it an instance member, or move it to the module",
          line: 4,
          column: 3,
          severity: .error
        ),
        DiagnosticSpec(
          message:
            "@JS on an initializer of a 'ViewState' subclass isn't bound to JavaScript: React creates the view's state with 'init()' when the view mounts, so JavaScript doesn't construct it. Remove @JS",
          line: 5,
          column: 3,
          severity: .error
        ),
        DiagnosticSpec(
          message:
            "A @JS member of a 'ViewState' subclass can't be 'static' or 'class': a SwiftUI view binds only the instance members of its state onto the view ref. Make it an instance member, or move it to the module",
          line: 6,
          column: 3,
          severity: .error
        ),
        DiagnosticSpec(
          message:
            "A @JS member of a 'ViewState' subclass can't be 'static' or 'class': a SwiftUI view binds only the instance members of its state onto the view ref. Make it an instance member, or move it to the module",
          line: 7,
          column: 3,
          severity: .error
        ),
      ]
    )
  }

  @Test
  func `@MainActor @JS function on a non-MainActor @SharedObject binds as a promise`() {
    assertExpansion(
      """
      @SharedObject
      public final class Player: SharedObject {
        @JS @MainActor func updateUI() -> Int { 1 }
      }
      """,
      expandedSource: """
        public final class Player: SharedObject {
          @MainActor func updateUI() -> Int { 1 }

          nonisolated public override class var _jsName: String {
            "Player"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Player.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
            prototype.setProperty("updateUI") { (this: borrowing JavaScriptBorrowedValue, arguments: consuming JavaScriptValuesBuffer, runtime: borrowing JavaScriptRuntime) in
              let _receiver = try SharedObject.reference(from: this.asObject(in: runtime), in: runtime, as: Player.self)
              guard arguments.count == 0 else {
                throw Exceptions.ArgumentsRangeMismatch((functionName: "updateUI", received: arguments.count, required: 0, maximum: 0))
              }
              return { runtime in
                let result = try await _receiver.call { _self in
                  _self.updateUI()
                }
                return try await runtime.execute {
                  return try Int.encode(result, in: runtime)
                }
              }
            }
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }
        }
        """
    )
  }

  @Test
  func `Explicit @MainActor on a @JS init offers removal fix-it only on a non-MainActor class`() {
    assertExpansion(
      """
      @SharedObject
      public final class Player: SharedObject {
        @JS @MainActor init() {}
      }
      """,
      expandedSource: """
        public final class Player: SharedObject {
          @MainActor init() {}

          nonisolated public override class var _jsName: String {
            "Player"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            Player.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "A @JS initializer can't be isolated to '@MainActor': JavaScript constructs an instance synchronously on the JavaScript thread. Remove '@MainActor', or expose a static @JS factory function instead",
          line: 3,
          column: 7,
          severity: .error,
          fixIts: [FixItSpec(message: "Remove '@MainActor'")]
        )
      ],
      fixedSource: """
        @SharedObject
        public final class Player: SharedObject {
          @JS init() {}
        }
        """
    )

    assertExpansion(
      """
      @MainActor
      @SharedObject
      public final class MainPlayer: SharedObject {
        @JS @MainActor init() {}
      }
      """,
      expandedSource: """
        @MainActor
        public final class MainPlayer: SharedObject {
          @MainActor init() {}

          nonisolated public override class var _jsName: String {
            "MainPlayer"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            MainPlayer.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "A @JS initializer can't be isolated to '@MainActor': JavaScript constructs an instance synchronously on the JavaScript thread. Mark the initializer 'nonisolated' or '@JavaScriptActor' instead, or expose a static @JS factory function",
          line: 4,
          column: 7,
          severity: .error
        )
      ]
    )
  }

  @Test
  func
    `@MainActor @SharedObject diagnoses invalid property, initializer, runtime, JSI value, and non-Sendable closure`()
  {
    assertExpansion(
      """
      @MainActor
      @SharedObject
      public final class BadState: SharedObject {
        @JS @MainActor var count: Int { 0 }
        @JS init() {}
        @JS func withRuntime(in runtime: borrowing JavaScriptRuntime) {}
        @JS func withJSValue(_ obj: JavaScriptObject) -> JavaScriptValue { .undefined() }
        @JS func withClosure(_ cb: (Int) -> Void) {}
      }
      """,
      expandedSource: """
        @MainActor
        public final class BadState: SharedObject {
          @MainActor var count: Int { 0 }
          init() {}
          func withRuntime(in runtime: borrowing JavaScriptRuntime) {}
          func withJSValue(_ obj: JavaScriptObject) -> JavaScriptValue { .undefined() }
          func withClosure(_ cb: (Int) -> Void) {}

          nonisolated public override class var _jsName: String {
            "BadState"
          }

          nonisolated public override class var _jsClassType: (any AnyJavaScriptClass.Type)? {
            BadState.self
          }

          nonisolated public override class var _jsSuperclassType: (any AnyJavaScriptClass.Type)? {
            super._jsClassType
          }

          @JavaScriptActor
          public override class func _decorateClass(prototype: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }

          @JavaScriptActor
          public override class func _decorateClass(constructor: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {
          }
        }
        """,
      diagnostics: [
        DiagnosticSpec(
          message:
            "A @JS property of a @SharedObject class can't be isolated to '@MainActor': JavaScript reads and writes it synchronously on the JavaScript thread. Remove '@MainActor', or use a @JS function, which returns a promise",
          line: 4,
          column: 7,
          severity: .error,
          fixIts: [FixItSpec(message: "Remove '@MainActor'")]
        ),
        DiagnosticSpec(
          message:
            "A @JS initializer can't inherit '@MainActor' from 'BadState': JavaScript constructs an instance synchronously on the JavaScript thread. Mark the initializer 'nonisolated' or '@JavaScriptActor', or expose a static @JS factory function instead",
          line: 5,
          column: 3,
          severity: .error
        ),
        DiagnosticSpec(
          message:
            "A @JS function can take the JavaScript runtime only when it's synchronous: the function runs on the main actor, and the runtime can be used only on the JavaScript thread. Remove the parameter, or make the function 'nonisolated' or '@JavaScriptActor' to run it on the JavaScript thread",
          line: 6,
          column: 36,
          severity: .error
        ),
        DiagnosticSpec(
          message:
            "'obj' can't be a 'JavaScriptObject' in a '@MainActor' @JS function: the function runs on the main actor, and a JavaScript value is valid only on the JavaScript thread. Take a native type that the value decodes to, such as a @Record, or make the function 'nonisolated' or '@JavaScriptActor' to run it on the JavaScript thread",
          line: 7,
          column: 31,
          severity: .error
        ),
        DiagnosticSpec(
          message:
            "A '@MainActor' @JS function can't return a 'JavaScriptValue': the function runs on the main actor, and a JavaScript value is valid only on the JavaScript thread. Return a native type that encodes to JavaScript, such as a @Record, or make the function 'nonisolated' or '@JavaScriptActor' to run it on the JavaScript thread",
          line: 7,
          column: 52,
          severity: .error
        ),
        DiagnosticSpec(
          message:
            "The closure 'cb' of a '@MainActor' @JS function must be '@Sendable': the binding creates it on the JavaScript thread, and the function runs on the main actor. Mark its type '@Sendable', or make the function 'nonisolated' or '@JavaScriptActor' to run it on the JavaScript thread",
          line: 8,
          column: 30,
          severity: .error
        ),
      ]
    )
  }
}
