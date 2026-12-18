import Foundation
@_exported import RexcCoreC
#if canImport(ExpoModulesCore)
import ExpoModulesCore
#endif

// The binary encoding of the values that cross between Swift and Rust: Expo Modules 2.0's binary format, the one its
// Kotlin trampolines read and write on Android, so one Rust codec (`rust/rexc/src/codec.rs`) serves both platforms.
// The generated code on each side writes the fields of a record or the arguments of a call in declaration order, so
// nothing is self-describing:
//
// - Bool, Int8, UInt8: 1 byte. Int16/UInt16, Int32/UInt32, Float: 2/4 bytes. Int, Int64, UInt, UInt64, Double:
//   8 bytes. All little-endian.
// - String: an Int32 prefix; >= 0 is that many ASCII bytes, < 0 is that many UTF-16LE code units. URL crosses as its
//   absolute string.
// - Data: an Int32 count, then the raw bytes (Kotlin's `ByteArray` inside a buffered value).
// - Optional: 1 presence byte (0 = none, anything else = some), then the value.
// - Array, Set: an Int32 count, then the elements. Dictionary<String, V>: an Int32 count, then key and value pairs.
// - Date: seconds since 1970 as a Double.
// - A @RexcRecord: its stored properties in declaration order. A RexcEnum: its raw value.
//
// Non-ASCII text costs a UTF-8 to UTF-16 transcoding each way (DESIGN.md, "The manifest"); bulk text such as
// terminal output should cross as `Data`.

/// How a platform object (`SharedRef<T>`) crosses in a buffer: arguments and payloads are lent, results are given
/// (DESIGN.md, "Platform objects"). A lent pointer is +0, valid while the writer's side keeps the object for the call,
/// and the reader takes a retain of its own; a given pointer carries a retain that the reader adopts. The defaults
/// (writers give, readers take their own) leak an object, never free one early, when a site forgets to say.
public enum RexcHandles: Sendable {
  case lent
  case given
}

/// Appends encoded values to a growable malloc buffer that Rust frees.
public struct RexcWriter: ~Copyable {
  @usableFromInline var ptr: UnsafeMutablePointer<UInt8>?
  @usableFromInline var len: Int = 0
  @usableFromInline var cap: Int = 0
  /// How the platform objects written here cross.
  public let handles: RexcHandles

  @inlinable public init() { handles = .given }

  @inlinable public init(handles: RexcHandles) { self.handles = handles }

  @inlinable public init(capacity: Int) {
    handles = .given
    reserve(capacity)
  }

  @inlinable
  mutating func reserve(_ extra: Int) {
    let needed = len + extra
    if needed <= cap { return }
    var newCap = Swift.max(cap * 2, 64)
    while newCap < needed { newCap *= 2 }
    ptr = realloc(ptr, newCap)?.assumingMemoryBound(to: UInt8.self)
    cap = newCap
  }

  @inlinable
  public mutating func writeBytes(_ source: UnsafeRawBufferPointer) {
    guard source.count > 0 else { return }
    reserve(source.count)
    (ptr! + len).update(from: source.baseAddress!.assumingMemoryBound(to: UInt8.self), count: source.count)
    len += source.count
  }

  @inlinable
  public mutating func writeFixed<T: FixedWidthInteger>(_ value: T) {
    reserve(MemoryLayout<T>.size)
    withUnsafeBytes(of: value.littleEndian) { bytes in
      UnsafeMutableRawPointer(ptr! + len).copyMemory(from: bytes.baseAddress!, byteCount: bytes.count)
    }
    len += MemoryLayout<T>.size
  }

  /// A length or count prefix: a little-endian Int32, as Expo's binary format writes it.
  @inlinable
  public mutating func writeCount(_ count: Int) {
    precondition(count <= Int(Int32.max), "Rexc: a length of \(count) doesn't fit Expo's Int32 prefix")
    writeFixed(Int32(count))
  }

  /// Moves the bytes into `out`, which Rust then owns.
  public consuming func finish(into out: UnsafeMutablePointer<rexc_buf>) {
    out.pointee = rexc_buf(ptr: ptr, len: len, cap: cap)
    discard self
  }

  /// A writer dropped without `finish` frees its bytes.
  deinit {
    free(ptr)
  }
}

/// Reads encoded values from a buffer that the caller keeps alive during the call.
public struct RexcReader: ~Copyable {
  @usableFromInline let base: UnsafePointer<UInt8>?
  @usableFromInline let count: Int
  @usableFromInline var offset: Int = 0
  /// How the platform objects read here crossed.
  public let handles: RexcHandles

  @inlinable
  public init(_ pointer: UnsafeRawPointer?, _ count: Int, handles: RexcHandles = .lent) {
    self.base = pointer?.assumingMemoryBound(to: UInt8.self)
    self.count = count
    self.handles = handles
  }

  @inlinable
  public mutating func readFixed<T: FixedWidthInteger>(_: T.Type) throws(RexcDecodeError) -> T {
    let size = MemoryLayout<T>.size
    guard offset + size <= count, let base else { throw RexcDecodeError.truncated }
    var value: T = 0
    withUnsafeMutableBytes(of: &value) { bytes in
      bytes.copyMemory(from: UnsafeRawBufferPointer(start: base + offset, count: size))
    }
    offset += size
    return T(littleEndian: value)
  }

  /// A length or count prefix (a little-endian Int32), checked against the bytes left so a corrupt count can't
  /// make the decoder reserve memory it will never fill.
  @inlinable
  public mutating func readCount() throws(RexcDecodeError) -> Int {
    let value = Int(try readFixed(Int32.self))
    guard value >= 0 else { throw RexcDecodeError.invalid("negative count \(value)") }
    guard value <= count - offset else { throw RexcDecodeError.truncated }
    return value
  }

  @inlinable
  public mutating func readBytes(_ length: Int) throws(RexcDecodeError) -> UnsafeRawBufferPointer {
    guard length >= 0, offset + length <= count else { throw RexcDecodeError.truncated }
    let start = base.map { UnsafeRawPointer($0 + offset) }
    offset += length
    return UnsafeRawBufferPointer(start: start, count: length)
  }
}

public enum RexcDecodeError: Error, Sendable, CustomStringConvertible {
  case truncated
  case invalid(String)
  /// A value that decoded but is refused, with the code callers see (a closed `RexcBuffer`).
  case coded(code: String, message: String)

  public var description: String {
    switch self {
    case .truncated: return "Rexc: the encoded value ended early"
    case .invalid(let reason): return "Rexc: invalid encoded value: \(reason)"
    case .coded(_, let message): return message
    }
  }
}

public protocol RexcEncodable {
  func rexcEncode(into writer: inout RexcWriter)
}

public protocol RexcDecodable {
  init(rexcFrom reader: inout RexcReader) throws(RexcDecodeError)
}

public typealias RexcCodable = RexcEncodable & RexcDecodable

// MARK: - Scalars

extension Bool: RexcCodable {
  @inlinable public func rexcEncode(into writer: inout RexcWriter) { writer.writeFixed(UInt8(self ? 1 : 0)) }
  @inlinable public init(rexcFrom reader: inout RexcReader) throws(RexcDecodeError) {
    self = try reader.readFixed(UInt8.self) != 0
  }
}

extension Int: RexcCodable {
  @inlinable public func rexcEncode(into writer: inout RexcWriter) { writer.writeFixed(Int64(self)) }
  @inlinable public init(rexcFrom reader: inout RexcReader) throws(RexcDecodeError) {
    self = Int(try reader.readFixed(Int64.self))
  }
}

extension Int8: RexcCodable {
  @inlinable public func rexcEncode(into writer: inout RexcWriter) { writer.writeFixed(self) }
  @inlinable public init(rexcFrom reader: inout RexcReader) throws(RexcDecodeError) { self = try reader.readFixed(Int8.self) }
}
extension Int16: RexcCodable {
  @inlinable public func rexcEncode(into writer: inout RexcWriter) { writer.writeFixed(self) }
  @inlinable public init(rexcFrom reader: inout RexcReader) throws(RexcDecodeError) { self = try reader.readFixed(Int16.self) }
}
extension Int32: RexcCodable {
  @inlinable public func rexcEncode(into writer: inout RexcWriter) { writer.writeFixed(self) }
  @inlinable public init(rexcFrom reader: inout RexcReader) throws(RexcDecodeError) { self = try reader.readFixed(Int32.self) }
}
extension Int64: RexcCodable {
  @inlinable public func rexcEncode(into writer: inout RexcWriter) { writer.writeFixed(self) }
  @inlinable public init(rexcFrom reader: inout RexcReader) throws(RexcDecodeError) { self = try reader.readFixed(Int64.self) }
}
extension UInt8: RexcCodable {
  @inlinable public func rexcEncode(into writer: inout RexcWriter) { writer.writeFixed(self) }
  @inlinable public init(rexcFrom reader: inout RexcReader) throws(RexcDecodeError) { self = try reader.readFixed(UInt8.self) }
}
extension UInt16: RexcCodable {
  @inlinable public func rexcEncode(into writer: inout RexcWriter) { writer.writeFixed(self) }
  @inlinable public init(rexcFrom reader: inout RexcReader) throws(RexcDecodeError) { self = try reader.readFixed(UInt16.self) }
}
extension UInt32: RexcCodable {
  @inlinable public func rexcEncode(into writer: inout RexcWriter) { writer.writeFixed(self) }
  @inlinable public init(rexcFrom reader: inout RexcReader) throws(RexcDecodeError) { self = try reader.readFixed(UInt32.self) }
}
extension UInt64: RexcCodable {
  @inlinable public func rexcEncode(into writer: inout RexcWriter) { writer.writeFixed(self) }
  @inlinable public init(rexcFrom reader: inout RexcReader) throws(RexcDecodeError) { self = try reader.readFixed(UInt64.self) }
}
extension UInt: RexcCodable {
  @inlinable public func rexcEncode(into writer: inout RexcWriter) { writer.writeFixed(UInt64(self)) }
  @inlinable public init(rexcFrom reader: inout RexcReader) throws(RexcDecodeError) {
    self = UInt(try reader.readFixed(UInt64.self))
  }
}

extension Double: RexcCodable {
  @inlinable public func rexcEncode(into writer: inout RexcWriter) { writer.writeFixed(bitPattern) }
  @inlinable public init(rexcFrom reader: inout RexcReader) throws(RexcDecodeError) {
    self = Double(bitPattern: try reader.readFixed(UInt64.self))
  }
}

extension Float: RexcCodable {
  @inlinable public func rexcEncode(into writer: inout RexcWriter) { writer.writeFixed(bitPattern) }
  @inlinable public init(rexcFrom reader: inout RexcReader) throws(RexcDecodeError) {
    self = Float(bitPattern: try reader.readFixed(UInt32.self))
  }
}

// MARK: - Strings and bytes

extension String: RexcCodable {
  /// ASCII as its bytes; anything else as UTF-16LE code units, which Swift transcodes from its native UTF-8.
  @inlinable
  public func rexcEncode(into writer: inout RexcWriter) {
    var copy = self
    let wroteASCII = copy.withUTF8 { utf8 -> Bool in
      guard _rexcIsASCII(utf8) else { return false }
      writer.writeCount(utf8.count)
      writer.writeBytes(UnsafeRawBufferPointer(utf8))
      return true
    }
    if wroteASCII { return }
    let units = utf16.count
    precondition(units <= Int(Int32.max), "Rexc: a string of \(units) UTF-16 units doesn't fit Expo's Int32 prefix")
    writer.writeFixed(Int32(-units))
    writer.reserve(units * 2)
    // Apple platforms are little-endian, so the units go in as they are.
    var target = UnsafeMutableRawPointer(writer.ptr! + writer.len)
    for unit in utf16 {
      target.storeBytes(of: unit, as: UInt16.self)
      target += 2
    }
    writer.len += units * 2
  }

  @inlinable
  public init(rexcFrom reader: inout RexcReader) throws(RexcDecodeError) {
    let prefix = Int(try reader.readFixed(Int32.self))
    if prefix >= 0 {
      self = String(decoding: try reader.readBytes(prefix), as: UTF8.self)
      return
    }
    let units = -prefix
    let bytes = try reader.readBytes(units * 2)
    guard let start = bytes.baseAddress else {
      self = ""
      return
    }
    if Int(bitPattern: start) % 2 == 0 {
      self = String(decoding: UnsafeBufferPointer(start: start.assumingMemoryBound(to: UInt16.self), count: units), as: UTF16.self)
    } else {
      self = String(decoding: (0..<units).map { bytes.loadUnaligned(fromByteOffset: $0 * 2, as: UInt16.self) }, as: UTF16.self)
    }
  }
}

/// Whether the bytes are all ASCII, eight at a time.
@inlinable
public func _rexcIsASCII(_ bytes: UnsafeBufferPointer<UInt8>) -> Bool {
  guard let base = bytes.baseAddress else { return true }
  let raw = UnsafeRawPointer(base)
  var index = 0
  var bits: UInt64 = 0
  while index + 8 <= bytes.count {
    bits |= raw.loadUnaligned(fromByteOffset: index, as: UInt64.self)
    index += 8
  }
  while index < bytes.count {
    bits |= UInt64(base[index])
    index += 1
  }
  return bits & 0x8080_8080_8080_8080 == 0
}

extension Data: RexcCodable {
  public func rexcEncode(into writer: inout RexcWriter) {
    writer.writeCount(count)
    withUnsafeBytes { writer.writeBytes($0) }
  }

  public init(rexcFrom reader: inout RexcReader) throws(RexcDecodeError) {
    let length = try reader.readCount()
    self = Data(try reader.readBytes(length))
  }
}

extension URL: RexcCodable {
  public func rexcEncode(into writer: inout RexcWriter) {
    absoluteString.rexcEncode(into: &writer)
  }

  public init(rexcFrom reader: inout RexcReader) throws(RexcDecodeError) {
    let string = try String(rexcFrom: &reader)
    guard let url = URL(string: string) else { throw RexcDecodeError.invalid("not a URL: \(string)") }
    self = url
  }
}

extension Date: RexcCodable {
  public func rexcEncode(into writer: inout RexcWriter) {
    timeIntervalSince1970.rexcEncode(into: &writer)
  }

  public init(rexcFrom reader: inout RexcReader) throws(RexcDecodeError) {
    self = Date(timeIntervalSince1970: try Double(rexcFrom: &reader))
  }
}

// MARK: - Containers

extension Optional: RexcEncodable where Wrapped: RexcEncodable {
  @inlinable
  public func rexcEncode(into writer: inout RexcWriter) {
    switch self {
    case .none: writer.writeFixed(UInt8(0))
    case .some(let value):
      writer.writeFixed(UInt8(1))
      value.rexcEncode(into: &writer)
    }
  }
}

extension Optional: RexcDecodable where Wrapped: RexcDecodable {
  @inlinable
  public init(rexcFrom reader: inout RexcReader) throws(RexcDecodeError) {
    // Expo's presence byte: any value but 0 is present.
    self = try reader.readFixed(UInt8.self) == 0 ? .none : .some(try Wrapped(rexcFrom: &reader))
  }
}

extension Array: RexcEncodable where Element: RexcEncodable {
  @inlinable
  public func rexcEncode(into writer: inout RexcWriter) {
    writer.writeCount(count)
    for element in self { element.rexcEncode(into: &writer) }
  }
}

extension Array: RexcDecodable where Element: RexcDecodable {
  @inlinable
  public init(rexcFrom reader: inout RexcReader) throws(RexcDecodeError) {
    let count = try reader.readCount()
    var result: [Element] = []
    result.reserveCapacity(Swift.min(count, 1 << 16))
    for _ in 0..<count { result.append(try Element(rexcFrom: &reader)) }
    self = result
  }
}

extension Set: RexcEncodable where Element: RexcEncodable {
  public func rexcEncode(into writer: inout RexcWriter) {
    writer.writeCount(count)
    for element in self { element.rexcEncode(into: &writer) }
  }
}

extension Set: RexcDecodable where Element: RexcDecodable {
  public init(rexcFrom reader: inout RexcReader) throws(RexcDecodeError) {
    let count = try reader.readCount()
    var result = Set<Element>()
    for _ in 0..<count { result.insert(try Element(rexcFrom: &reader)) }
    self = result
  }
}

extension Dictionary: RexcEncodable where Key == String, Value: RexcEncodable {
  public func rexcEncode(into writer: inout RexcWriter) {
    writer.writeCount(count)
    for (key, value) in self {
      key.rexcEncode(into: &writer)
      value.rexcEncode(into: &writer)
    }
  }
}

extension Dictionary: RexcDecodable where Key == String, Value: RexcDecodable {
  public init(rexcFrom reader: inout RexcReader) throws(RexcDecodeError) {
    let count = try reader.readCount()
    var result: [String: Value] = [:]
    for _ in 0..<count {
      let key = try String(rexcFrom: &reader)
      result[key] = try Value(rexcFrom: &reader)
    }
    self = result
  }
}

/// A string-backed enum that crosses to Rust as its raw value. Declare the conformance next to
/// Expo's `Enumerable`: `enum Mode: String, Enumerable, RexcEnum`.
#if canImport(ExpoModulesCore)
/// A Swift enum that crosses to Rust by its raw value. With Expo it is also an `Enumerable`, which
/// JavaScript receives the same way, so one conformance serves both.
public protocol RexcEnum: RexcCodable, RawRepresentable, Enumerable where RawValue: RexcCodable {}
#else
/// A Swift enum that crosses to Rust by its raw value.
public protocol RexcEnum: RexcCodable, RawRepresentable, CaseIterable, RexcNodeRepresentable where RawValue: RexcCodable {}
#endif

extension RexcEnum {
  public func rexcEncode(into writer: inout RexcWriter) {
    rawValue.rexcEncode(into: &writer)
  }

  public init(rexcFrom reader: inout RexcReader) throws(RexcDecodeError) {
    let raw = try RawValue(rexcFrom: &reader)
    guard let value = Self(rawValue: raw) else {
      throw RexcDecodeError.invalid("no case of \(Self.self) has the raw value \(raw)")
    }
    self = value
  }
}

/// The Swift spelling of `()` for the generated thunks: a function without a result encodes nothing.
public struct RexcVoid: RexcCodable, Sendable {
  @inlinable public init() {}
  @inlinable public func rexcEncode(into writer: inout RexcWriter) {}
  @inlinable public init(rexcFrom reader: inout RexcReader) throws(RexcDecodeError) {}
}
