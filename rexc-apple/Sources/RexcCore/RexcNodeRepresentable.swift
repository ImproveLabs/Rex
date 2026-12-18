import Foundation

// The value protocol of the Node half (spike/node-host): `@RexcModule` emits, where RexcNodeAPI can be
// imported, one Node-API function per `@Rexc` member that converts each argument straight from its
// `napi_value` by the parameter's static type, calls the member and converts the result, the way
// Expo's `_decorateModule` does over JSI. RexcCore only declares the protocol: its values are Node-API
// handles (`napi_value`, `napi_env`) as opaque pointers, so RexcCore needs no Node-API. RexcNodeAPI
// conforms Swift's types; `@RexcRecord` conforms each record, and a RexcEnum conforms through its raw
// value. In a build without RexcNodeAPI nothing calls these, and the defaults below stand in.

/// A conversion between JavaScript and Swift failed, or JavaScript threw while converting.
public struct RexcNodeError: Error, Sendable {
  public enum Kind: Sendable {
    /// A JavaScript exception is already pending (a Node-API call failed, a getter threw).
    case pending
    /// A value of the wrong type: JavaScript gets a TypeError.
    case type
    /// A number out of range: JavaScript gets a RangeError.
    case range
  }

  public var kind: Kind
  public var code: String
  /// What is wrong, without where: `must be a string`.
  public var message: String
  /// Where, outermost first: `argument 'item' of store`, `field 'tags'`, `element 2`.
  public var path: [String] = []

  public init(_ kind: Kind, code: String, _ message: String) {
    self.kind = kind
    self.code = code
    self.message = message
  }

  public static var pending: RexcNodeError { RexcNodeError(.pending, code: "", "") }

  /// The same error, one level further out.
  public func at(_ place: @autoclosure () -> String) -> RexcNodeError {
    guard kind != .pending else { return self }
    var outer = self
    outer.path.insert(place(), at: 0)
    return outer
  }

  /// `rexc-node: argument 'item' of store field 'tags' must be an array`.
  public var description: String {
    "rexc-node: " + (path + [message]).joined(separator: " ")
  }
}

/// A Swift value that converts to and from a JavaScript value of a Node-API environment.
public protocol RexcNodeRepresentable {
  /// The value of `value` (a `napi_value`) in `env` (a `napi_env`).
  static func _rexcNodeDecode(_ value: OpaquePointer, _ env: OpaquePointer) throws(RexcNodeError) -> Self
  /// A new JavaScript value (a `napi_value`) in `env`.
  func _rexcNodeEncode(_ env: OpaquePointer) throws(RexcNodeError) -> OpaquePointer
}

extension RexcNodeRepresentable {
  public static func _rexcNodeDecode(_ value: OpaquePointer, _ env: OpaquePointer) throws(RexcNodeError) -> Self {
    fatalError("\(Self.self) was built without RexcNodeAPI: its Node half is missing")
  }

  public func _rexcNodeEncode(_ env: OpaquePointer) throws(RexcNodeError) -> OpaquePointer {
    fatalError("\(Self.self) was built without RexcNodeAPI: its Node half is missing")
  }
}

#if !canImport(ExpoModulesCore)
/// A RexcEnum crosses as its raw value, checked against its cases.
extension RexcEnum {
  public static func _rexcNodeDecode(_ value: OpaquePointer, _ env: OpaquePointer) throws(RexcNodeError) -> Self {
    guard let rawType = RawValue.self as? any RexcNodeRepresentable.Type else {
      fatalError("\(RawValue.self), the raw type of \(Self.self), has no Node half")
    }
    let cases = allCases.map(\.rawValue)
    let raw: any RexcNodeRepresentable
    do {
      raw = try rawType._rexcNodeDecode(value, env)
    } catch {
      guard error.kind != .pending else { throw error }
      throw RexcNodeError(.type, code: "ERR_ARGUMENT_CAST", "must be one of \(cases) (\(Self.self))")
    }
    guard let rawValue = raw as? RawValue, let result = Self(rawValue: rawValue) else {
      throw RexcNodeError(.type, code: "ERR_ARGUMENT_CAST", "must be one of \(cases) (\(Self.self)), not \(String(reflecting: raw))")
    }
    return result
  }

  public func _rexcNodeEncode(_ env: OpaquePointer) throws(RexcNodeError) -> OpaquePointer {
    guard let raw = rawValue as? any RexcNodeRepresentable else {
      fatalError("\(RawValue.self), the raw type of \(Self.self), has no Node half")
    }
    return try raw._rexcNodeEncode(env)
  }
}
#endif
