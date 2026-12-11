import ExpoModulesMacrosCore
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacros
import SwiftSyntaxMacrosGenericTestSupport
import Testing

private let macroSpecs: [String: MacroSpec] = [
  "OptimizedFunction": MacroSpec(type: OptimizedFunctionAttachedMacro.self)
]

private func assertExpansion(
  _ original: String,
  expandedSource expected: String,
  diagnostics: [DiagnosticSpec] = [],
  fileID: StaticString = #fileID,
  filePath: StaticString = #filePath,
  line: UInt = #line,
  column: UInt = #column
) {
  assertMacroExpansion(
    original,
    expandedSource: expected,
    diagnostics: diagnostics,
    macroSpecs: macroSpecs,
    indentationWidth: .spaces(2),
    failureHandler: recordIssue,
    fileID: fileID,
    filePath: filePath,
    line: line,
    column: column
  )
}

@Suite("@OptimizedFunction macro")
struct ExpoModulesMacrosTests {
  @Test
  func `Double, Double -> Double descriptor`() {
    assertExpansion(
      """
      @OptimizedFunction
      private func addNumbers(a: Double, b: Double) -> Double {
        return a + b
      }
      """,
      expandedSource: """
        private func addNumbers(a: Double, b: Double) -> Double {
          return a + b
        }

        private func addNumbers() -> OptimizedFunctionDescriptor {
          return OptimizedSyncFunctionDefinition.createDescriptor(
            typeEncoding: "d@?dd",
            argsCount: 2,
            block: (addNumbers as @convention(block) (Double, Double) -> Double) as AnyObject
          )
        }
        """
    )
  }

  @Test
  func `Int, Int -> Int descriptor`() {
    assertExpansion(
      """
      @OptimizedFunction
      private func addInts(a: Int, b: Int) -> Int {
        return a + b
      }
      """,
      expandedSource: """
        private func addInts(a: Int, b: Int) -> Int {
          return a + b
        }

        private func addInts() -> OptimizedFunctionDescriptor {
          return OptimizedSyncFunctionDefinition.createDescriptor(
            typeEncoding: "q@?qq",
            argsCount: 2,
            block: (addInts as @convention(block) (Int, Int) -> Int) as AnyObject
          )
        }
        """
    )
  }

  @Test
  func `single parameter descriptor`() {
    assertExpansion(
      """
      @OptimizedFunction
      private func double(x: Double) -> Double {
        return x * 2
      }
      """,
      expandedSource: """
        private func double(x: Double) -> Double {
          return x * 2
        }

        private func double() -> OptimizedFunctionDescriptor {
          return OptimizedSyncFunctionDefinition.createDescriptor(
            typeEncoding: "d@?d",
            argsCount: 1,
            block: (double as @convention(block) (Double) -> Double) as AnyObject
          )
        }
        """
    )
  }

  @Test
  func `void return descriptor`() {
    assertExpansion(
      """
      @OptimizedFunction
      private func doNothing() {
        print("nothing")
      }
      """,
      expandedSource: """
        private func doNothing() {
          print("nothing")
        }

        private func doNothing() -> OptimizedFunctionDescriptor {
          return OptimizedSyncFunctionDefinition.createDescriptor(
            typeEncoding: "v@?",
            argsCount: 0,
            block: (doNothing as @convention(block) () -> Void) as AnyObject
          )
        }
        """
    )
  }

  @Test
  func `String parameters descriptor`() {
    assertExpansion(
      """
      @OptimizedFunction
      private func concat(a: String, b: String) -> String {
        return a + b
      }
      """,
      expandedSource: """
        private func concat(a: String, b: String) -> String {
          return a + b
        }

        private func concat() -> OptimizedFunctionDescriptor {
          return OptimizedSyncFunctionDefinition.createDescriptor(
            typeEncoding: "@@?@@",
            argsCount: 2,
            block: (concat as @convention(block) (String, String) -> String) as AnyObject
          )
        }
        """
    )
  }

  @Test
  func `Bool parameter descriptor`() {
    assertExpansion(
      """
      @OptimizedFunction
      private func negate(value: Bool) -> Bool {
        return !value
      }
      """,
      expandedSource: """
        private func negate(value: Bool) -> Bool {
          return !value
        }

        private func negate() -> OptimizedFunctionDescriptor {
          return OptimizedSyncFunctionDefinition.createDescriptor(
            typeEncoding: "B@?B",
            argsCount: 1,
            block: (negate as @convention(block) (Bool) -> Bool) as AnyObject
          )
        }
        """
    )
  }

  @Test
  func `throwing function with void return descriptor`() {
    assertExpansion(
      """
      @OptimizedFunction
      private func validateValue(value: Double) throws {
        if value < 0 {
          throw NSError(domain: "ValidationError", code: 1)
        }
      }
      """,
      expandedSource: """
        private func validateValue(value: Double) throws {
          if value < 0 {
            throw NSError(domain: "ValidationError", code: 1)
          }
        }

        private func validateValue() -> OptimizedFunctionDescriptor {
          let _impl: (Double) throws -> Void = validateValue
          let _wrapper: @convention(block) (Double) -> Void = { arg0 in
            do {
              try _impl(arg0)
            } catch {
              let nsError: NSError
              if let expoError = error as? Exception {
                nsError = NSError(domain: "dev.expo.modules", code: 0, userInfo: [
                  "name": expoError.name,
                  "code": expoError.code,
                  "message": expoError.debugDescription,
                ])
              } else {
                nsError = error as NSError
              }
              let exception = NSException(
                name: NSExceptionName(nsError.userInfo["name"] as? String ?? "SwiftError"),
                reason: nsError.userInfo["message"] as? String ?? nsError.localizedDescription,
                userInfo: nsError.userInfo
              )
              exception.raise()
            }
          }
          return OptimizedSyncFunctionDefinition.createDescriptor(
            typeEncoding: "v@?d",
            argsCount: 1,
            block: _wrapper as AnyObject
          )
        }
        """
    )
  }

  @Test
  func `throwing function with return value descriptor`() {
    assertExpansion(
      """
      @OptimizedFunction
      private func divide(a: Double, b: Double) throws -> Double {
        if b == 0 {
          throw NSError(domain: "MathError", code: 1)
        }
        return a / b
      }
      """,
      expandedSource: """
        private func divide(a: Double, b: Double) throws -> Double {
          if b == 0 {
            throw NSError(domain: "MathError", code: 1)
          }
          return a / b
        }

        private func divide() -> OptimizedFunctionDescriptor {
          let _impl: (Double, Double) throws -> Double = divide
          let _wrapper: @convention(block) (Double, Double) -> Double = { arg0, arg1 in
            do {
              return try _impl(arg0, arg1)
            } catch {
              let nsError: NSError
              if let expoError = error as? Exception {
                nsError = NSError(domain: "dev.expo.modules", code: 0, userInfo: [
                  "name": expoError.name,
                  "code": expoError.code,
                  "message": expoError.debugDescription,
                ])
              } else {
                nsError = error as NSError
              }
              let exception = NSException(
                name: NSExceptionName(nsError.userInfo["name"] as? String ?? "SwiftError"),
                reason: nsError.userInfo["message"] as? String ?? nsError.localizedDescription,
                userInfo: nsError.userInfo
              )
              exception.raise()
              fatalError("Unreachable")
            }
          }
          return OptimizedSyncFunctionDefinition.createDescriptor(
            typeEncoding: "d@?dd",
            argsCount: 2,
            block: _wrapper as AnyObject
          )
        }
        """
    )
  }

  @Test
  func `throwing function with no parameters descriptor`() {
    assertExpansion(
      """
      @OptimizedFunction
      private func getConfig() throws -> String {
        throw NSError(domain: "ConfigError", code: 404)
      }
      """,
      expandedSource: """
        private func getConfig() throws -> String {
          throw NSError(domain: "ConfigError", code: 404)
        }

        private func getConfig() -> OptimizedFunctionDescriptor {
          let _impl: () throws -> String = getConfig
          let _wrapper: @convention(block) () -> String = {
            do {
              return try _impl()
            } catch {
              let nsError: NSError
              if let expoError = error as? Exception {
                nsError = NSError(domain: "dev.expo.modules", code: 0, userInfo: [
                  "name": expoError.name,
                  "code": expoError.code,
                  "message": expoError.debugDescription,
                ])
              } else {
                nsError = error as NSError
              }
              let exception = NSException(
                name: NSExceptionName(nsError.userInfo["name"] as? String ?? "SwiftError"),
                reason: nsError.userInfo["message"] as? String ?? nsError.localizedDescription,
                userInfo: nsError.userInfo
              )
              exception.raise()
              fatalError("Unreachable")
            }
          }
          return OptimizedSyncFunctionDefinition.createDescriptor(
            typeEncoding: "@@?",
            argsCount: 0,
            block: _wrapper as AnyObject
          )
        }
        """
    )
  }

  @Test
  func `unsupported parameter type is a diagnostic`() {
    assertExpansion(
      """
      struct MyStruct {
        let value: Int
      }

      @OptimizedFunction
      private func processStruct(data: MyStruct) -> String {
        return "processed"
      }
      """,
      expandedSource: """
        struct MyStruct {
          let value: Int
        }
        private func processStruct(data: MyStruct) -> String {
          return "processed"
        }
        """,
      diagnostics: [
        DiagnosticSpec(message: "Unsupported parameter type: MyStruct", line: 5, column: 1)
      ]
    )
  }

  @Test
  func `unsupported return type is a diagnostic`() {
    assertExpansion(
      """
      struct MyStruct {
        let value: Int
      }

      @OptimizedFunction
      private func createStruct(value: Int) -> MyStruct {
        return MyStruct(value: value)
      }
      """,
      expandedSource: """
        struct MyStruct {
          let value: Int
        }
        private func createStruct(value: Int) -> MyStruct {
          return MyStruct(value: value)
        }
        """,
      diagnostics: [
        DiagnosticSpec(message: "Unsupported return type: MyStruct", line: 5, column: 1)
      ]
    )
  }

  @Test
  func `unsupported array parameter type is a diagnostic`() {
    assertExpansion(
      """
      @OptimizedFunction
      private func processArray(items: [Int]) -> Int {
        return items.count
      }
      """,
      expandedSource: """
        private func processArray(items: [Int]) -> Int {
          return items.count
        }
        """,
      diagnostics: [
        DiagnosticSpec(message: "Unsupported parameter type: [Int]", line: 1, column: 1)
      ]
    )
  }

  @Test
  func `unsupported optional parameter type is a diagnostic`() {
    assertExpansion(
      """
      @OptimizedFunction
      private func processOptional(value: Int?) -> Bool {
        return value != nil
      }
      """,
      expandedSource: """
        private func processOptional(value: Int?) -> Bool {
          return value != nil
        }
        """,
      diagnostics: [
        DiagnosticSpec(message: "Unsupported parameter type: Int?", line: 1, column: 1)
      ]
    )
  }

  @Test
  func `async, variadic, generic, and static functions produce diagnostics`() {
    assertExpansion(
      """
      @OptimizedFunction
      private func fetch() async -> Int { 1 }
      @OptimizedFunction
      private func sum(values: Int...) -> Int { 0 }
      @OptimizedFunction
      private func identity<T>(value: T) -> T { value }
      @OptimizedFunction
      private static func helper() -> Int { 1 }
      """,
      expandedSource: """
        private func fetch() async -> Int { 1 }
        private func sum(values: Int...) -> Int { 0 }
        private func identity<T>(value: T) -> T { value }
        private static func helper() -> Int { 1 }
        """,
      diagnostics: [
        DiagnosticSpec(message: "@OptimizedFunction cannot be applied to 'async' functions", line: 1, column: 1),
        DiagnosticSpec(
          message: "@OptimizedFunction cannot be applied to functions with variadic parameters",
          line: 3,
          column: 1
        ),
        DiagnosticSpec(message: "@OptimizedFunction cannot be applied to generic functions", line: 5, column: 1),
        DiagnosticSpec(
          message: "@OptimizedFunction cannot be applied to 'static' or 'class' functions",
          line: 7,
          column: 1
        ),
      ]
    )
  }

  @Test
  func `throws(Never) emits the non-throwing descriptor`() {
    assertExpansion(
      """
      @OptimizedFunction
      private func nonThrowing(x: Int) throws(Never) -> Int { x }
      """,
      expandedSource: """
        private func nonThrowing(x: Int) throws(Never) -> Int { x }

        private func nonThrowing() -> OptimizedFunctionDescriptor {
          return OptimizedSyncFunctionDefinition.createDescriptor(
            typeEncoding: "q@?q",
            argsCount: 1,
            block: (nonThrowing as @convention(block) (Int) -> Int) as AnyObject
          )
        }
        """
    )
  }
}
