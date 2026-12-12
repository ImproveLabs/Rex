import Foundation

// MARK: - Rust closures

/// A closure that Rust passed for a closure parameter of a `@Rex` member. The thunk decodes it and wraps it in a Swift
/// closure of the member's parameter type, which encodes the arguments, calls Rust inline on the calling thread and
/// decodes the result. Rust's closure lives while Swift keeps this object; its Rust owner can still revoke it
/// (`Callback` dropped), and then a call fails with `RexRustError` (`ERR_REX_CLOSURE_DROPPED`) instead of crashing.
///
/// In the arguments it is four little-endian u64: the context, the call function (sync or async, by the parameter's
/// type), the drop function and the slot function (0 for an async closure), which takes primitives as they are.
public final class RexRustFunction: RexDecodable, @unchecked Sendable {
  @usableFromInline let context: UnsafeMutableRawPointer?
  @usableFromInline let function: UnsafeRawPointer?
  let drop: rex_drop_fn?
  @usableFromInline let slots: rex_closure_slots_fn?

  public init(rexFrom reader: inout RexReader) throws(RexDecodeError) {
    let context = try reader.readFixed(UInt64.self)
    let function = try reader.readFixed(UInt64.self)
    let drop = try reader.readFixed(UInt64.self)
    let slots = try reader.readFixed(UInt64.self)
    guard function != 0 else { throw RexDecodeError.invalid("a Rust closure without a function") }
    self.context = UnsafeMutableRawPointer(bitPattern: UInt(context))
    self.function = UnsafeRawPointer(bitPattern: UInt(function))
    self.drop = drop == 0 ? nil : unsafeBitCast(UnsafeRawPointer(bitPattern: UInt(drop))!, to: rex_drop_fn.self)
    self.slots = slots == 0 ? nil : unsafeBitCast(UnsafeRawPointer(bitPattern: UInt(slots))!, to: rex_closure_slots_fn.self)
  }

  deinit {
    drop?(context)
  }

  /// Calls a sync Rust closure with the arguments, on the calling thread.
  @inlinable
  public func call<each A: RexEncodable, R: RexDecodable>(_ arguments: repeat each A) throws -> R {
    // A platform object among the arguments is lent for the call; one in the result is given (DESIGN.md).
    var writer = RexWriter(handles: .lent)
    for argument in repeat each arguments {
      argument.rexEncode(into: &writer)
    }
    var input = rex_buf(ptr: nil, len: 0, cap: 0)
    writer.finish(into: &input)
    defer { free(input.ptr) }
    var out = rex_buf(ptr: nil, len: 0, cap: 0)
    let call = unsafeBitCast(function, to: rex_closure_call_fn.self)
    let status = call(context, input.ptr, input.len, &out)
    defer { free(out.ptr) }
    var reader = RexReader(out.ptr, out.len, handles: .given)
    guard status == Int32(REX_OK) else {
      throw RexRustError(status: status, reader: &reader)
    }
    return try R(rexFrom: &reader)
  }

  /// Calls a sync Rust closure whose arguments and result are all primitives (`RexSlot`): each crosses as a 64-bit
  /// slot on the stack, so a call encodes nothing and allocates nothing. The macro calls this for a closure parameter
  /// of only `Bool`, `Int32`, `Int`, `Int64`, `Float` and `Double` (and `Void` results).
  @inlinable
  public func callSlots<each A: RexSlot, R: RexSlot>(_ arguments: repeat each A) throws -> R {
    guard let slots else { return try call(repeat each arguments) }
    var input: (Int64, Int64, Int64, Int64, Int64, Int64, Int64, Int64) = (0, 0, 0, 0, 0, 0, 0, 0)
    withUnsafeMutableBytes(of: &input) { raw in
      var index = 0
      for argument in repeat each arguments {
        raw.storeBytes(of: argument.rexSlot, toByteOffset: index * 8, as: Int64.self)
        index += 1
      }
    }
    var result: Int64 = 0
    var error = rex_buf(ptr: nil, len: 0, cap: 0)
    let status = withUnsafeBytes(of: &input) { raw in
      slots(context, raw.baseAddress!.assumingMemoryBound(to: Int64.self), &result, &error)
    }
    guard status == Int32(REX_OK) else {
      defer { free(error.ptr) }
      var reader = RexReader(error.ptr, error.len, handles: .given)
      throw RexRustError(status: status, reader: &reader)
    }
    return R(rexSlot: result)
  }

  /// Calls an async Rust closure: Rust runs its future, and the call resumes when it completes. Cancelling the Swift
  /// task doesn't cancel the Rust future: the call still waits for it.
  public func callAsync<each A: RexEncodable, R: RexDecodable & Sendable>(_ arguments: repeat each A) async throws -> R {
    var writer = RexWriter()
    for argument in repeat each arguments {
      argument.rexEncode(into: &writer)
    }
    var input = rex_buf(ptr: nil, len: 0, cap: 0)
    writer.finish(into: &input)
    defer { free(input.ptr) }
    let call = unsafeBitCast(function, to: rex_closure_async_fn.self)
    let context = self.context
    let bytes = input
    // The completion keeps `self` alive until Rust completes: Rust's closure must outlive its future.
    return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<R, any Error>) in
        let box = RexClosureCompletion { [self] status, reader in
          withExtendedLifetime(self) {}
          do {
            guard status == Int32(REX_OK) else {
              throw RexRustError(status: status, reader: &reader)
            }
            continuation.resume(returning: try R(rexFrom: &reader))
          } catch {
            continuation.resume(throwing: error)
          }
        }
        call(context, bytes.ptr, bytes.len, Unmanaged.passRetained(box).toOpaque(), rexClosureComplete)
    }
  }
}

/// A value that crosses to a Rust closure as one 64-bit slot (`RexRustFunction.callSlots`): an integer or `Bool` as its
/// value, a `Float` or `Double` as its IEEE bits, zero-extended; `RexVoid` as 0. Rust reads the same slots.
public protocol RexSlot: RexEncodable, RexDecodable {
  init(rexSlot: Int64)
  var rexSlot: Int64 { get }
}

extension Bool: RexSlot {
  @inlinable public init(rexSlot: Int64) { self = rexSlot != 0 }
  @inlinable public var rexSlot: Int64 { self ? 1 : 0 }
}

extension Int32: RexSlot {
  @inlinable public init(rexSlot: Int64) { self = Int32(truncatingIfNeeded: rexSlot) }
  @inlinable public var rexSlot: Int64 { Int64(self) }
}

extension Int: RexSlot {
  @inlinable public init(rexSlot: Int64) { self = Int(truncatingIfNeeded: rexSlot) }
  @inlinable public var rexSlot: Int64 { Int64(self) }
}

extension Int64: RexSlot {
  @inlinable public init(rexSlot: Int64) { self = rexSlot }
  @inlinable public var rexSlot: Int64 { self }
}

extension Float: RexSlot {
  @inlinable public init(rexSlot: Int64) { self = Float(bitPattern: UInt32(truncatingIfNeeded: rexSlot)) }
  @inlinable public var rexSlot: Int64 { Int64(UInt64(bitPattern)) }
}

extension Double: RexSlot {
  @inlinable public init(rexSlot: Int64) { self = Double(bitPattern: UInt64(bitPattern: rexSlot)) }
  @inlinable public var rexSlot: Int64 { Int64(bitPattern: bitPattern) }
}

extension RexVoid: RexSlot {
  @inlinable public init(rexSlot: Int64) {}
  @inlinable public var rexSlot: Int64 { 0 }
}

/// The completion of an async Rust closure, which Rust calls once.
final class RexClosureCompletion: @unchecked Sendable {
  let body: (Int32, inout RexReader) -> Void

  init(_ body: @escaping (Int32, inout RexReader) -> Void) {
    self.body = body
  }
}

private let rexClosureComplete: rex_complete_fn = { context, status, pointer, count in
  let completion = Unmanaged<RexClosureCompletion>.fromOpaque(context!).takeRetainedValue()
  var reader = RexReader(pointer, count)
  completion.body(status, &reader)
}

/// The error of a Rust closure: what it returned as an error, a panic (`ERR_REX_PANIC`), or a closure that its Rust
/// owner dropped (`ERR_REX_CLOSURE_DROPPED`). JavaScript and Rust callers of the member get its code.
public struct RexRustError: CodedError, Sendable {
  public let code: String
  public let message: String
  public var description: String { message }

  @usableFromInline init(status: Int32, reader: inout RexReader) {
    let code = (try? String(rexFrom: &reader)) ?? "ERR_UNKNOWN"
    let message = (try? String(rexFrom: &reader)) ?? ""
    self.code = status == Int32(REX_DROPPED) && code == "ERR_UNKNOWN" ? "ERR_REX_CLOSURE_DROPPED" : code
    self.message = message
  }
}
