import Foundation

// Helpers that the `@RexModule` thunks call, kept here so the generated code stays small.

@inlinable
public func _rexDecode<T: RexDecodable>(_ reader: inout RexReader) throws(RexDecodeError) -> T {
  try T(rexFrom: &reader)
}

/// Completes an async call whose arguments could not be decoded, without starting a task.
public func _rexFailDecoding(
  _ error: any Error,
  context: UnsafeMutableRawPointer?,
  complete: rex_complete_fn
) -> UnsafeMutableRawPointer? {
  var writer = RexWriter()
  _rexEncodeError(error, into: &writer)
  var out = rex_buf(ptr: nil, len: 0, cap: 0)
  writer.finish(into: &out)
  complete(context, Int32(REX_DECODE_ERROR), out.ptr, out.len)
  free(out.ptr)
  return nil
}
