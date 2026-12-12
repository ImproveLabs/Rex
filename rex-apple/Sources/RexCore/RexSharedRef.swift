import Foundation
#if canImport(ExpoModulesCore)
import ExpoModulesCore
#endif

// Platform objects (DESIGN.md, "Platform objects"): a `@Rex` member, closure or event that declares Expo's
// `SharedRef<T>` passes Rust a reference to `ref`, the object it carries, for any class `T`. In the call's buffer the
// object is its pointer, an Int64, after a presence byte when optional; arguments and payloads are lent, results
// are given (`RexHandles`). Swift wraps an object Rust hands over in a new `SharedRef<T>`.

#if !canImport(ExpoModulesCore)
/// Expo's `SharedRef<RefType>`: a native object held by reference. With expo-modules-core it is Expo's own class, which
/// JavaScript also receives; without it, only Rust takes one.
open class SharedRef<RefType>: @unchecked Sendable {
  /// The object it carries, which is what crosses to Rust.
  public let ref: RefType

  public init(_ ref: RefType) {
    self.ref = ref
  }
}
#endif

extension SharedRef: _RexLayout where RefType: AnyObject {}

extension SharedRef: RexEncodable where RefType: AnyObject {
  /// The object's pointer: +0 into a lending writer (the caller keeps `self` for the call), +1 into a giving one.
  @inlinable
  public func rexEncode(into writer: inout RexWriter) {
    let pointer = writer.handles == .given
      ? Unmanaged.passRetained(ref).toOpaque()
      : Unmanaged.passUnretained(ref).toOpaque()
    writer.writeFixed(Int64(Int(bitPattern: pointer)))
  }
}

/// A `SharedRef<T>` read from a buffer: the generated code decodes one through it, since Expo's `SharedRef` is an open
/// class that can't take an initializer requirement.
public struct _RexRef<T: AnyObject>: RexDecodable {
  public let value: SharedRef<T>

  public init(rexFrom reader: inout RexReader) throws(RexDecodeError) {
    value = SharedRef(try _rexReadObject(&reader, as: T.self))
  }
}

/// A `SharedRef<T>?` read from a buffer: a presence byte, then the object.
public struct _RexOptionalRef<T: AnyObject>: RexDecodable {
  public let value: SharedRef<T>?

  public init(rexFrom reader: inout RexReader) throws(RexDecodeError) {
    value = try reader.readFixed(UInt8.self) == 0 ? nil : SharedRef(try _rexReadObject(&reader, as: T.self))
  }
}

/// Reads an object pointer, takes Swift's own reference to it (adopting a given one), and checks its class: an object
/// of another class fails with Expo's `ERR_ARGUMENT_CAST` before the member runs. A Core Foundation `T` can't be
/// checked (Swift's cast to one always succeeds).
@usableFromInline
func _rexReadObject<T: AnyObject>(_ reader: inout RexReader, as type: T.Type) throws(RexDecodeError) -> T {
  let bits = try reader.readFixed(Int64.self)
  guard let pointer = UnsafeRawPointer(bitPattern: Int(bits)) else {
    throw RexDecodeError.invalid("a SharedRef pointer was null")
  }
  let unmanaged = Unmanaged<AnyObject>.fromOpaque(pointer)
  let object = reader.handles == .given ? unmanaged.takeRetainedValue() : unmanaged.takeUnretainedValue()
  guard let typed = object as? T else {
    throw RexDecodeError.coded(
      code: "ERR_ARGUMENT_CAST",
      message: "Rex: a SharedRef<\(T.self)> was given an object of class \(Swift.type(of: object))"
    )
  }
  return typed
}
