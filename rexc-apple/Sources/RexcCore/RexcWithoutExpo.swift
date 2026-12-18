// The part of Expo's API that a Rexc module's source uses, for builds without expo-modules-core (a
// SwiftPM service with Rust linked in and no React Native). The names, signatures and behavior copy
// expo-modules-core (`ios/Core/Exceptions/CodedError.swift`, `Exception.swift`), so the same module source compiles in both
// builds. With expo-modules-core present, none of this is declared and Expo's own types are used.

#if !canImport(ExpoModulesCore)
import Foundation

/// Without Expo, a payload only has to cross to Rust.
public typealias _RexcJavaScriptPayload = Any

extension RexcEventDispatcher {
  @inlinable func _dispatchToJavaScript(_ event: String) {}
  @inlinable func _dispatchToJavaScript<Payload>(_ event: String, _ payload: sending Payload) {}
}

/// Expo's `CodedError`: an error with a code, which JavaScript and Rust receive.
public protocol CodedError: Error, CustomStringConvertible {
  var code: String { get }
  var description: String { get }
}

extension CodedError {
  public var code: String {
    return _rexcErrorCode(from: String(describing: type(of: self)))
  }

  public var description: String {
    return localizedDescription
  }
}

/// Expo's `Exception`, with the members that a module uses to throw: subclass it and override
/// `reason` (and `code`), or create it with a name, a description and a code.
open class Exception: CodedError, CustomStringConvertible, CustomDebugStringConvertible, @unchecked Sendable {
  open lazy var name: String = String(describing: Self.self)

  open var reason: String {
    customReason ?? "undefined reason"
  }

  let customCode: String?
  let customReason: String?
  let file: String
  let line: UInt

  public init(file: String = #fileID, line: UInt = #line, function: String = #function) {
    self.customCode = nil
    self.customReason = nil
    self.file = file
    self.line = line
  }

  public init(
    name: String,
    description: String,
    code: String? = nil,
    file: String = #fileID,
    line: UInt = #line,
    function: String = #function
  ) {
    self.customCode = code
    self.customReason = description
    self.file = file
    self.line = line
    self.name = name
  }

  open var code: String {
    customCode ?? _rexcErrorCode(from: name)
  }

  open var cause: Error?

  open lazy var description: String = {
    guard let cause else { return reason }
    return reason + "\n→ Caused by: " + String(describing: cause)
  }()

  open var debugDescription: String {
    "\(name): \(reason) (at \(file):\(line))"
  }

  open var message: String {
    description
  }
}

/// The code of an error type, as Expo derives it: `ClipboardEmptyException` → `ERR_CLIPBOARD_EMPTY`.
func _rexcErrorCode(from typeName: String) -> String {
  var name = typeName
  if let generic = name.firstIndex(of: "<") {
    name = String(name[..<generic])
  }
  for suffix in ["Error", "Exception"] where name.hasSuffix(suffix) {
    name = String(name.dropLast(suffix.count))
    break
  }
  var result = ""
  var previous: Character?
  for character in name {
    if character.isUppercase, previous != nil {
      result.append("_")
    }
    result.append(character)
    previous = character
  }
  return "ERR_" + result.uppercased()
}

#endif
