import Foundation

// Helpers that the `@RexcModule` thunks call, kept here so the generated code stays small.

@inlinable
public func _rexcDecode<T: RexcDecodable>(_ reader: inout RexcReader) throws(RexcDecodeError) -> T {
  try T(rexcFrom: &reader)
}

/// Completes an async call whose arguments could not be decoded, without starting a task.
public func _rexcFailDecoding(
  _ error: any Error,
  context: UnsafeMutableRawPointer?,
  complete: rexc_complete_fn
) -> UnsafeMutableRawPointer? {
  var writer = RexcWriter()
  _rexcEncodeError(error, into: &writer)
  var out = rexc_buf(ptr: nil, len: 0, cap: 0)
  writer.finish(into: &out)
  complete(context, Int32(REXC_DECODE_ERROR), out.ptr, out.len)
  free(out.ptr)
  return nil
}
