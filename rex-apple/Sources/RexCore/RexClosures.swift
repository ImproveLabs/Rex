import Foundation

// MARK: - Rust closures

/// A closure that Rust passed for a closure parameter of a `@Rex` member. The thunk decodes it and wraps it in a Swift
/// closure of the member's parameter type, which encodes the arguments, calls Rust inline on the calling thread and
/// decodes the result. Rust's closure lives while Swift keeps this object; its Rust owner can still revoke it
/// (`Callback` dropped), and then a call fails with `RexRustError` (`ERR_REX_CLOSURE_DROPPED`) instead of crashing.
///
/// In the arguments it is three little-endian u64: the context, the call function (sync or async, by the parameter's
/// type) and the drop function.
public final class RexRustFunction: RexDecodable, @unchecked Sendable {
  @usableFromInline let context: UnsafeMutableRawPointer?
  @usableFromInline let function: UnsafeRawPointer?
  let drop: rex_drop_fn?

  public init(rexFrom reader: inout RexReader) throws(RexDecodeError) {
    let context = try reader.readFixed(UInt64.self)
    let function = try reader.readFixed(UInt64.self)
    let drop = try reader.readFixed(UInt64.self)
    guard function != 0 else { throw RexDecodeError.invalid("a Rust closure without a function") }
    self.context = UnsafeMutableRawPointer(bitPattern: UInt(context))
    self.function = UnsafeRawPointer(bitPattern: UInt(function))
    self.drop = drop == 0 ? nil : unsafeBitCast(UnsafeRawPointer(bitPattern: UInt(drop))!, to: rex_drop_fn.self)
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
