// The Swift half of the Apple floors: the cheapest mechanism the platform offers for each operation Rexc exposes,
// written without Rexc. Every entry point is a `@c` function that Rust calls directly (static link, `bl`).
// Built by ../build.rs with `swiftc -O -wmo`.
import Dispatch
import Foundation
import Synchronization

/// Keeps a value alive and observed without letting the optimizer see through the call.
@_optimize(none) @inline(never) public func blackHole<T>(_ x: T) {}
@_optimize(none) @inline(never) public func opaque<T>(_ x: T) -> T { x }

// MARK: 1. Sync calls

@c public func fl_noop() {}
@c public func fl_add(_ a: Int32, _ b: Int32) -> Int32 { a &+ b }
/// Rexc's direct shape: instance first, error out-parameter last.
@c public func fl_add_rexc_shape(
  _ instance: UnsafeRawPointer?, _ a: Int32, _ b: Int32, _ error: UnsafeMutablePointer<fl_str>?
) -> Int32 { a &+ b }

// MARK: 2. Property get

public final class Module {
  public var ready = true
  /// Without Swift's dynamic exclusivity check (swift_beginAccess), which every class `var` access pays.
  @exclusivity(unchecked) public var readyUnchecked = true
  public let readyLet = true
  public var counter = 0
  public var token = Token()
  public static let shared = Module()
}

@c public func fl_module() -> UnsafeMutableRawPointer { Unmanaged.passUnretained(Module.shared).toOpaque() }
@c public func fl_ready_var(_ instance: UnsafeMutableRawPointer) -> Bool {
  Unmanaged<Module>.fromOpaque(instance)._withUnsafeGuaranteedRef { $0.ready }
}
@c public func fl_ready_unchecked(_ instance: UnsafeMutableRawPointer) -> Bool {
  Unmanaged<Module>.fromOpaque(instance)._withUnsafeGuaranteedRef { $0.readyUnchecked }
}
@c public func fl_ready_let(_ instance: UnsafeMutableRawPointer) -> Bool {
  Unmanaged<Module>.fromOpaque(instance)._withUnsafeGuaranteedRef { $0.readyLet }
}
@c public func fl_ready_retained(_ instance: UnsafeMutableRawPointer) -> Bool {
  Unmanaged<Module>.fromOpaque(instance).takeUnretainedValue().ready
}
@c public func fl_ready_static() -> Bool { Module.shared.ready }

// MARK: 3. Strings

@c public func fl_s_decoding(_ p: UnsafePointer<UInt8>, _ n: Int) {
  blackHole(String(decoding: UnsafeBufferPointer(start: p, count: n), as: UTF8.self))
}
@c public func fl_s_uninit(_ p: UnsafePointer<UInt8>, _ n: Int) {
  blackHole(String(unsafeUninitializedCapacity: n) { buffer in
    buffer.baseAddress!.update(from: p, count: n)
    return n
  })
}
@c public func fl_s_validating(_ p: UnsafePointer<UInt8>, _ n: Int) {
  blackHole(String(validating: UnsafeBufferPointer(start: p, count: n), as: UTF8.self))
}
/// The stdlib's own non-validating initializer, `String._uncheckedFromUTF8`: `@usableFromInline` (so exported and
/// ABI-stable), not public API. Declaring it with `@_silgen_name` clashes with the stdlib's serialized SIL, so it is
/// looked up once and called as a thin function (a static method's thin metatype takes no register).
typealias UncheckedInit = @convention(thin) (UnsafeBufferPointer<UInt8>) -> String
typealias UncheckedInitASCII = @convention(thin) (UnsafeBufferPointer<UInt8>, Bool) -> String
let uncheckedInit = unsafeBitCast(
  dlsym(UnsafeMutableRawPointer(bitPattern: -2), "$sSS18_uncheckedFromUTF8ySSSRys5UInt8VGFZ")!, to: UncheckedInit.self)
let uncheckedInitASCII = unsafeBitCast(
  dlsym(UnsafeMutableRawPointer(bitPattern: -2), "$sSS18_uncheckedFromUTF8_7isASCIISSSRys5UInt8VG_SbtFZ")!,
  to: UncheckedInitASCII.self)
@inline(__always) func _stringUncheckedFromUTF8(_ bytes: UnsafeBufferPointer<UInt8>) -> String { uncheckedInit(bytes) }
@inline(__always) func _stringUncheckedFromUTF8(_ bytes: UnsafeBufferPointer<UInt8>, isASCII: Bool) -> String {
  uncheckedInitASCII(bytes, isASCII)
}
@c public func fl_s_unchecked(_ p: UnsafePointer<UInt8>, _ n: Int) {
  blackHole(_stringUncheckedFromUTF8(UnsafeBufferPointer(start: p, count: n)))
}
@c public func fl_s_unchecked_ascii(_ p: UnsafePointer<UInt8>, _ n: Int, _ isASCII: Bool) {
  blackHole(_stringUncheckedFromUTF8(UnsafeBufferPointer(start: p, count: n), isASCII: isASCII))
}
@c public func fl_s_cstring(_ p: UnsafePointer<CChar>) { blackHole(String(cString: p)) }
@c public func fl_s_ns_nocopy(_ p: UnsafePointer<UInt8>, _ n: Int) {
  let ns = NSString(
    bytesNoCopy: UnsafeMutableRawPointer(mutating: p), length: n, encoding: String.Encoding.utf8.rawValue,
    freeWhenDone: false)!
  blackHole(ns as String)
}
/// The bridged string forced native, as its first `withUTF8` or Swift-side use would.
@c public func fl_s_ns_nocopy_used(_ p: UnsafePointer<UInt8>, _ n: Int) {
  let ns = NSString(
    bytesNoCopy: UnsafeMutableRawPointer(mutating: p), length: n, encoding: String.Encoding.utf8.rawValue,
    freeWhenDone: false)!
  var s = ns as String
  s.withUTF8 { blackHole($0.count) }
  blackHole(s)
}
/// A reference, not a String: what a non-validating init could cost at best (allocate, copy, free).
@c public func fl_s_memcpy_ref(_ p: UnsafePointer<UInt8>, _ n: Int) {
  let m = UnsafeMutableRawPointer.allocate(byteCount: n + 32, alignment: 16)
  m.copyMemory(from: p, byteCount: n)
  blackHole(m)
  m.deallocate()
}
/// Expo's layout: ASCII arrives as bytes (n >= 0), anything else as UTF-16LE units (count -n).
@c public func fl_s_expo(_ p: UnsafeRawPointer, _ n: Int) {
  if n >= 0 {
    blackHole(String(decoding: UnsafeBufferPointer(start: p.assumingMemoryBound(to: UInt8.self), count: n), as: UTF8.self))
  } else {
    blackHole(String(decoding: UnsafeBufferPointer(start: p.assumingMemoryBound(to: UInt16.self), count: -n), as: UTF16.self))
  }
}
@c public func fl_s_utf16_foundation(_ p: UnsafePointer<UInt16>, _ n: Int) {
  blackHole(String(utf16CodeUnits: p, count: n))
}

/// A Swift-owned String, made once (native UTF-8 storage, or NSString-backed as Foundation APIs return them).
@c public func fl_s_make(_ p: UnsafePointer<UInt8>, _ n: Int, _ bridged: Bool) -> UnsafeMutableRawPointer {
  let slot = UnsafeMutablePointer<String>.allocate(capacity: 1)
  if bridged {
    let ns = NSString(bytes: p, length: n, encoding: String.Encoding.utf8.rawValue)!
    slot.initialize(to: ns as String)
  } else {
    slot.initialize(to: String(decoding: UnsafeBufferPointer(start: p, count: n), as: UTF8.self))
  }
  return UnsafeMutableRawPointer(slot)
}
/// Lends the string's UTF-8 to Rust for the length of the call.
@c public func fl_s_with_utf8(_ slot: UnsafeMutableRawPointer, _ ctx: UnsafeMutableRawPointer?, _ cb: fl_bytes_cb) {
  slot.assumingMemoryBound(to: String.self).pointee.withUTF8 { cb(ctx, $0.baseAddress, $0.count) }
}
/// The same from a copy, so an NSString-backed source is transcoded on every call (the original stays bridged).
@c public func fl_s_with_utf8_copy(_ slot: UnsafeMutableRawPointer, _ ctx: UnsafeMutableRawPointer?, _ cb: fl_bytes_cb) {
  var s = slot.assumingMemoryBound(to: String.self).pointee
  s.withUTF8 { cb(ctx, $0.baseAddress, $0.count) }
}
@c public func fl_s_utf8cstring(_ slot: UnsafeMutableRawPointer, _ ctx: UnsafeMutableRawPointer?, _ cb: fl_bytes_cb) {
  slot.assumingMemoryBound(to: String.self).pointee.utf8CString.withUnsafeBufferPointer {
    $0.withMemoryRebound(to: UInt8.self) { cb(ctx, $0.baseAddress, $0.count - 1) }
  }
}
/// Swift mallocs the copy and hands it over: Rust adopts it (its System allocator is malloc).
@c public func fl_s_malloc(_ slot: UnsafeMutableRawPointer, _ len: UnsafeMutablePointer<Int>) -> UnsafeMutableRawPointer? {
  slot.assumingMemoryBound(to: String.self).pointee.withUTF8 { u in
    let m = malloc(max(u.count, 1))!
    m.copyMemory(from: u.baseAddress!, byteCount: u.count)
    len.pointee = u.count
    return m
  }
}
/// Expo's layout out: ASCII bytes (returns n >= 0), else UTF-16LE units (returns -units), into Rust's buffer.
@c public func fl_s_expo_out(_ slot: UnsafeMutableRawPointer, _ out: UnsafeMutableRawPointer, _ capacity: Int) -> Int {
  let string = slot.assumingMemoryBound(to: String.self)
  let ascii = string.pointee.withUTF8 { u -> Int in
    var i = 0
    while i < u.count { if u[i] >= 0x80 { return -1 }; i += 1 }
    out.copyMemory(from: u.baseAddress!, byteCount: u.count)
    return u.count
  }
  if ascii >= 0 { return ascii }
  let units = UnsafeMutableBufferPointer(start: out.assumingMemoryBound(to: UInt16.self), count: capacity / 2)
  let (_, written) = units.initialize(from: string.pointee.utf16)
  return -written
}

/// Rust's bytes in, a Swift String made, its UTF-8 lent back for Rust to copy: an echo(String) floor.
@c public func fl_s_echo(_ p: UnsafePointer<UInt8>, _ n: Int, _ ctx: UnsafeMutableRawPointer?, _ cb: fl_bytes_cb) {
  var s = opaque(String(decoding: UnsafeBufferPointer(start: p, count: n), as: UTF8.self))
  s.withUTF8 { cb(ctx, $0.baseAddress, $0.count) }
}

// MARK: 4. Bytes

/// Rust's bytes in as Data, lent back: an echo(Data) floor.
@c public func fl_d_echo(_ p: UnsafeRawPointer, _ n: Int, _ ctx: UnsafeMutableRawPointer?, _ cb: fl_bytes_cb) {
  opaque(Data(bytes: p, count: n)).withUnsafeBytes { cb(ctx, $0.baseAddress!.assumingMemoryBound(to: UInt8.self), $0.count) }
}

@c public func fl_d_copy(_ p: UnsafeRawPointer, _ n: Int) { blackHole(Data(bytes: p, count: n)) }
@c public func fl_d_nocopy(_ p: UnsafeRawPointer, _ n: Int) {
  blackHole(Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: p), count: n, deallocator: .none))
}
@c public func fl_d_array(_ p: UnsafeRawPointer, _ n: Int) { blackHole([UInt8](UnsafeRawBufferPointer(start: p, count: n))) }
@c public func fl_d_make(_ p: UnsafeRawPointer, _ n: Int) -> UnsafeMutableRawPointer {
  let slot = UnsafeMutablePointer<Data>.allocate(capacity: 1)
  slot.initialize(to: Data(bytes: p, count: n))
  return UnsafeMutableRawPointer(slot)
}
@c public func fl_d_with(_ slot: UnsafeMutableRawPointer, _ ctx: UnsafeMutableRawPointer?, _ cb: fl_bytes_cb) {
  slot.assumingMemoryBound(to: Data.self).pointee.withUnsafeBytes {
    cb(ctx, $0.baseAddress!.assumingMemoryBound(to: UInt8.self), $0.count)
  }
}
@c public func fl_d_malloc(_ slot: UnsafeMutableRawPointer, _ len: UnsafeMutablePointer<Int>) -> UnsafeMutableRawPointer? {
  slot.assumingMemoryBound(to: Data.self).pointee.withUnsafeBytes { u in
    let m = malloc(max(u.count, 1))!
    m.copyMemory(from: u.baseAddress!, byteCount: u.count)
    len.pointee = u.count
    return m
  }
}

// MARK: 5. Records

public struct ClipItem {
  var text: String
  var tags: [String]
  var pinned: Bool
  var score: Double?
}

@inline(never) func member(_ item: ClipItem) -> ClipItem { item }

@inline(__always) func string(_ s: fl_str) -> String {
  String(decoding: UnsafeBufferPointer(start: s.ptr, count: s.len), as: UTF8.self)
}

@inline(__always) func decodeView(_ v: UnsafePointer<fl_item>) -> ClipItem {
  let count = v.pointee.tags_len
  let tags = [String](unsafeUninitializedCapacity: count) { buffer, initialized in
    for i in 0..<count { (buffer.baseAddress! + i).initialize(to: string(v.pointee.tags[i])) }
    initialized = count
  }
  return ClipItem(
    text: string(v.pointee.text), tags: tags, pinned: v.pointee.pinned,
    score: v.pointee.has_score ? v.pointee.score : nil)
}

/// Lends the record to Rust as views: the strings' bytes copied to the stack, since a small String has no address.
@inline(__always) func emitView(_ item: ClipItem, _ ctx: UnsafeMutableRawPointer?, _ cb: fl_item_cb) {
  var total = item.text.utf8.count
  for tag in item.tags { total += tag.utf8.count }
  withUnsafeTemporaryAllocation(of: UInt8.self, capacity: max(total, 1)) { bytes in
    withUnsafeTemporaryAllocation(of: fl_str.self, capacity: max(item.tags.count, 1)) { views in
      var offset = 0
      func put(_ s: String) -> fl_str {
        var s = s
        return s.withUTF8 { u in
          let at = bytes.baseAddress! + offset
          if u.count > 0 { at.update(from: u.baseAddress!, count: u.count) }
          offset += u.count
          return fl_str(ptr: UnsafePointer(at), len: u.count)
        }
      }
      let text = put(item.text)
      for (i, tag) in item.tags.enumerated() { views[i] = put(tag) }
      var out = fl_item(
        text: text, tags: UnsafePointer(views.baseAddress!), tags_len: item.tags.count, pinned: item.pinned,
        has_score: item.score != nil, score: item.score ?? 0)
      cb(ctx, &out)
    }
  }
}

@c public func fl_rec_view_rt(_ v: UnsafePointer<fl_item>, _ ctx: UnsafeMutableRawPointer?, _ cb: fl_item_cb) {
  emitView(member(decodeView(v)), ctx, cb)
}
@c public func fl_rec_view_in(_ v: UnsafePointer<fl_item>) { blackHole(decodeView(v)) }

/// The flat layout: u32 length + bytes per string, u32 tag count, u8 pinned, u8 has-score, f64 score (unaligned).
struct Reader {
  var p: UnsafeRawPointer
  @inline(__always) mutating func u32() -> Int { let v = p.loadUnaligned(as: UInt32.self); p += 4; return Int(v) }
  @inline(__always) mutating func u8() -> UInt8 { let v = p.load(as: UInt8.self); p += 1; return v }
  @inline(__always) mutating func f64() -> Double { let v = p.loadUnaligned(as: Double.self); p += 8; return v }
  @inline(__always) mutating func str() -> String {
    let n = u32()
    let s = String(decoding: UnsafeRawBufferPointer(start: p, count: n), as: UTF8.self)
    p += n
    return s
  }
}
struct Writer {
  var p: UnsafeMutableRawPointer
  let start: UnsafeMutableRawPointer
  init(_ p: UnsafeMutableRawPointer) { self.p = p; start = p }
  @inline(__always) mutating func u32(_ v: Int) { p.storeBytes(of: UInt32(truncatingIfNeeded: v), as: UInt32.self); p += 4 }
  @inline(__always) mutating func u8(_ v: UInt8) { p.storeBytes(of: v, as: UInt8.self); p += 1 }
  @inline(__always) mutating func f64(_ v: Double) { p.storeBytes(of: v, as: Double.self); p += 8 }
  @inline(__always) mutating func str(_ s: String) {
    var s = s
    s.withUTF8 { u in
      u32(u.count)
      if u.count > 0 { p.copyMemory(from: u.baseAddress!, byteCount: u.count) }
      p += u.count
    }
  }
  var count: Int { p - start }
}

@inline(__always) func decodeFlat(_ p: UnsafeRawPointer) -> ClipItem {
  var r = Reader(p: p)
  let text = r.str()
  let count = r.u32()
  let tags = [String](unsafeUninitializedCapacity: count) { buffer, initialized in
    for i in 0..<count { (buffer.baseAddress! + i).initialize(to: r.str()) }
    initialized = count
  }
  let pinned = r.u8() != 0
  let has = r.u8() != 0
  let score = r.f64()
  return ClipItem(text: text, tags: tags, pinned: pinned, score: has ? score : nil)
}

/// Decodes from Rust's buffer, runs the member, encodes the result into Rust's out buffer; returns its length.
@c public func fl_rec_flat_rt(_ input: UnsafeRawPointer, _ out: UnsafeMutableRawPointer) -> Int {
  let item = member(decodeFlat(input))
  var w = Writer(out)
  w.str(item.text)
  w.u32(item.tags.count)
  for tag in item.tags { w.str(tag) }
  w.u8(item.pinned ? 1 : 0)
  w.u8(item.score != nil ? 1 : 0)
  w.f64(item.score ?? 0)
  return w.count
}

@inline(never) func memberSample(_ s: fl_sample) -> fl_sample { var s = s; s.x += 1; return s }
@c public func fl_sample_ptr(_ i: UnsafePointer<fl_sample>, _ o: UnsafeMutablePointer<fl_sample>) {
  o.pointee = memberSample(i.pointee)
}
@c public func fl_sample_val(_ s: fl_sample) -> fl_sample { memberSample(s) }
@c public func fl_point_val(_ p: fl_point) -> fl_point { fl_point(x: p.x + 1, y: p.y) }
/// Field by field from a flat buffer (i32 id, u8 ok, f64 x, f64 y: 21 bytes) and back.
@c public func fl_sample_flat(_ input: UnsafeRawPointer, _ out: UnsafeMutableRawPointer) {
  var r = Reader(p: input)
  let id = Int32(truncatingIfNeeded: r.u32())
  let ok = r.u8() != 0
  let s = memberSample(fl_sample(id: id, ok: ok, x: r.f64(), y: r.f64()))
  var w = Writer(out)
  w.u32(Int(s.id))
  w.u8(s.ok ? 1 : 0)
  w.f64(s.x)
  w.f64(s.y)
}

@inline(never) func memberList(_ a: [fl_sample]) -> [fl_sample] { a }
/// A Swift [fl_sample] made from Rust's slice (one allocation, a memcpy), lent back to Rust.
@c public func fl_list_array(_ p: UnsafePointer<fl_sample>, _ n: Int, _ ctx: UnsafeMutableRawPointer?, _ cb: fl_samples_cb) {
  let result = memberList(Array(UnsafeBufferPointer(start: p, count: n)))
  result.withUnsafeBufferPointer { cb(ctx, $0.baseAddress, $0.count) }
}
/// Swift reads Rust's slice in place and writes into Rust's output: no Swift array.
@c public func fl_list_inplace(_ p: UnsafePointer<fl_sample>, _ n: Int, _ out: UnsafeMutablePointer<fl_sample>) {
  for i in 0..<n { out[i] = p[i]; out[i].x += 1 }
}
/// Field by field from a flat buffer into a Swift array, and back.
@c public func fl_list_flat(_ input: UnsafeRawPointer, _ n: Int, _ out: UnsafeMutableRawPointer) {
  var r = Reader(p: input)
  let a = [fl_sample](unsafeUninitializedCapacity: n) { buffer, initialized in
    for i in 0..<n {
      let id = Int32(truncatingIfNeeded: r.u32())
      let ok = r.u8() != 0
      buffer[i] = fl_sample(id: id, ok: ok, x: r.f64(), y: r.f64())
    }
    initialized = n
  }
  let result = memberList(a)
  var w = Writer(out)
  for s in result { w.u32(Int(s.id)); w.u8(s.ok ? 1 : 0); w.f64(s.x); w.f64(s.y) }
}

// MARK: 6. Async

@inline(never) func asyncMember() async -> Int { opaque(42) }

@c public func fl_task(_ ctx: UnsafeMutableRawPointer?, _ cb: fl_done) {
  Task { cb(ctx, await asyncMember()) }
}
@c public func fl_task_detached(_ ctx: UnsafeMutableRawPointer?, _ cb: fl_done) {
  Task.detached { cb(ctx, await asyncMember()) }
}
@c public func fl_task_immediate(_ ctx: UnsafeMutableRawPointer?, _ cb: fl_done) {
  Task.immediate { cb(ctx, await asyncMember()) }
}
@c public func fl_task_immediate_yield(_ ctx: UnsafeMutableRawPointer?, _ cb: fl_done) {
  Task.immediate {
    await Task.yield()
    cb(ctx, await asyncMember())
  }
}
@c public func fl_dispatch_global(_ ctx: UnsafeMutableRawPointer?, _ cb: fl_done) {
  DispatchQueue.global().async { cb(ctx, opaque(42)) }
}

final class Counter: @unchecked Sendable { let value = Atomic<Int>(0) }

/// Spawns n tasks without waiting on each, then waits for all: creation + scheduling + run, amortized.
@c public func fl_spawn_many(_ n: Int, _ detached: Bool) {
  let counter = Counter()
  for _ in 0..<n {
    if detached {
      Task.detached { counter.value.add(1, ordering: .relaxed) }
    } else {
      Task { counter.value.add(1, ordering: .relaxed) }
    }
  }
  while counter.value.load(ordering: .acquiring) < n { sched_yield() }
}
let globalCounter = Atomic<Int>(0)
/// n Task.immediate whose closure captures nothing.
@c public func fl_immediate_many_nocapture(_ n: Int) {
  for _ in 0..<n { Task.immediate { globalCounter.add(1, ordering: .relaxed) } }
}
/// n Task.immediate on the calling thread that never suspend.
@c public func fl_immediate_many(_ n: Int) {
  let counter = Counter()
  for _ in 0..<n { Task.immediate { counter.value.add(1, ordering: .relaxed) } }
  precondition(counter.value.load(ordering: .acquiring) == n)
}

/// Inside one task: n continuations resumed synchronously inside their own closure.
@c public func fl_continuation_loop(_ n: Int, _ checked: Bool) {
  let done = DispatchSemaphore(value: 0)
  Task {
    for _ in 0..<n {
      if checked {
        await withCheckedContinuation { $0.resume() }
      } else {
        await withUnsafeContinuation { $0.resume() }
      }
    }
    done.signal()
  }
  done.wait()
}
/// Inside one task: n awaits of an async function that never suspends.
@c public func fl_await_loop(_ n: Int) -> Int {
  let done = DispatchSemaphore(value: 0)
  let counter = Counter()
  Task {
    var acc = 0
    for _ in 0..<n { acc &+= await asyncMember() }
    counter.value.store(acc, ordering: .relaxed)
    done.signal()
  }
  done.wait()
  return counter.value.load(ordering: .relaxed)
}

final class PingPong: @unchecked Sendable {
  let flag = Atomic<Int>(0)
  let finished = Atomic<Bool>(false)
  var continuation: UnsafeContinuation<Void, Never>?
}
/// A task suspends on a continuation; a foreign (non-Swift-concurrency) thread spinning on a flag resumes it.
/// Per iteration: publish, foreign resume, the task rescheduled on the global executor.
@c public func fl_resume_pingpong(_ n: Int) {
  let pp = PingPong()
  let resumer = Thread {
    while true {
      if pp.flag.load(ordering: .acquiring) == 1 {
        pp.flag.store(0, ordering: .relaxed)
        pp.continuation!.resume()
      } else if pp.finished.load(ordering: .acquiring) {
        return
      }
    }
  }
  resumer.start()
  let done = DispatchSemaphore(value: 0)
  Task {
    for _ in 0..<n {
      await withUnsafeContinuation { c in
        pp.continuation = c
        pp.flag.store(1, ordering: .releasing)
      }
    }
    pp.finished.store(true, ordering: .releasing)
    done.signal()
  }
  done.wait()
}

// MARK: 7. Swift -> Rust closure

@c public func fl_closure_loop(_ n: Int, _ start: Int, _ ctx: UnsafeMutableRawPointer?, _ f: fl_step) -> Int {
  var v = start
  for _ in 0..<n { v = f(ctx, v) }
  return v
}
public final class ClosureBox {
  let plain: (Int) -> Int
  let throwing: (Int) throws -> Int
  init(plain: @escaping (Int) -> Int, throwing: @escaping (Int) throws -> Int) {
    self.plain = plain
    self.throwing = throwing
  }
}
@c public func fl_closure_wrap(_ ctx: UnsafeMutableRawPointer?, _ f: fl_step) -> UnsafeMutableRawPointer {
  let box = ClosureBox(plain: opaque({ f(ctx, $0) }), throwing: opaque({ f(ctx, $0) }))
  return Unmanaged.passRetained(box).toOpaque()
}
@c public func fl_closure_wrapped_loop(_ box: UnsafeMutableRawPointer, _ n: Int, _ start: Int, _ throwing: Bool) -> Int {
  Unmanaged<ClosureBox>.fromOpaque(box)._withUnsafeGuaranteedRef { box in
    var v = start
    if throwing {
      for _ in 0..<n { v = (try? box.throwing(v)) ?? 0 }
    } else {
      for _ in 0..<n { v = box.plain(v) }
    }
    return v
  }
}

// MARK: 8. Events

struct Tap {
  var kind: Int32
  var x: Double
  var y: Double
  var name: String
}
struct Subscriber {
  var ctx: UnsafeMutableRawPointer?
  var fn: fl_event_cb
  var fnS: fl_event_s_cb
  var fnB: fl_bytes_cb
}
public final class Hub: @unchecked Sendable {
  var plain: Subscriber?
  let atomic = Atomic<UnsafeMutableRawPointer?>(nil)
  let locked = Mutex<[Subscriber]>([])
  var buffer = UnsafeMutableRawPointer.allocate(byteCount: 256, alignment: 16)
}
@c public func fl_hub(_ ctx: UnsafeMutableRawPointer?, _ fn: fl_event_cb, _ fnS: fl_event_s_cb, _ fnB: fl_bytes_cb) -> UnsafeMutableRawPointer {
  let hub = Hub()
  let sub = Subscriber(ctx: ctx, fn: fn, fnS: fnS, fnB: fnB)
  hub.plain = sub
  let slot = UnsafeMutablePointer<Subscriber>.allocate(capacity: 1)
  slot.initialize(to: sub)
  hub.atomic.store(UnsafeMutableRawPointer(slot), ordering: .releasing)
  hub.locked.withLock { $0.append(sub) }
  return Unmanaged.passRetained(hub).toOpaque()
}
@inline(__always) func tap(_ i: Int) -> Tap { Tap(kind: Int32(truncatingIfNeeded: i), x: Double(i), y: 2, name: "tap") }

/// mode 0: plain stored subscriber; 1: atomic pointer load per event; 2: Mutex-guarded list per event;
/// 3: as 1 with a String field lent as a view; 4: as 1 with the record encoded into a flat buffer.
@c public func fl_emit(_ hubPointer: UnsafeMutableRawPointer, _ n: Int, _ mode: Int) {
  Unmanaged<Hub>.fromOpaque(hubPointer)._withUnsafeGuaranteedRef { hub in
    switch mode {
    case 0:
      for i in 0..<n {
        let t = tap(i)
        let s = hub.plain!
        var e = fl_event(kind: t.kind, x: t.x, y: t.y)
        s.fn(s.ctx, &e)
      }
    case 1:
      for i in 0..<n {
        let t = tap(i)
        guard let raw = hub.atomic.load(ordering: .acquiring) else { continue }
        let s = raw.assumingMemoryBound(to: Subscriber.self)
        var e = fl_event(kind: t.kind, x: t.x, y: t.y)
        s.pointee.fn(s.pointee.ctx, &e)
      }
    case 2:
      for i in 0..<n {
        let t = tap(i)
        let s = hub.locked.withLock { $0.first! }
        var e = fl_event(kind: t.kind, x: t.x, y: t.y)
        s.fn(s.ctx, &e)
      }
    case 3:
      for i in 0..<n {
        var t = tap(i)
        guard let raw = hub.atomic.load(ordering: .acquiring) else { continue }
        let s = raw.assumingMemoryBound(to: Subscriber.self)
        t.name.withUTF8 { u in
          var e = fl_event_s(kind: t.kind, x: t.x, y: t.y, name: fl_str(ptr: u.baseAddress, len: u.count))
          s.pointee.fnS(s.pointee.ctx, &e)
        }
      }
    default:
      for i in 0..<n {
        let t = tap(i)
        guard let raw = hub.atomic.load(ordering: .acquiring) else { continue }
        let s = raw.assumingMemoryBound(to: Subscriber.self)
        var w = Writer(hub.buffer)
        w.u32(Int(t.kind))
        w.f64(t.x)
        w.f64(t.y)
        w.str(t.name)
        s.pointee.fnB(s.pointee.ctx, hub.buffer.assumingMemoryBound(to: UInt8.self), w.count)
      }
    }
  }
}

// MARK: 9. SharedRef

public final class Token {
  @exclusivity(unchecked) public var hits = 0
}
@c public func fl_ref_token(_ instance: UnsafeMutableRawPointer) -> UnsafeMutableRawPointer {
  Unmanaged<Module>.fromOpaque(instance)._withUnsafeGuaranteedRef { Unmanaged.passRetained($0.token).toOpaque() }
}
final class WeakBox { weak var object: AnyObject? }
nonisolated(unsafe) var weakBoxes: [WeakBox] = []
/// A Token that something also references weakly, as Rexc's fixture (Liveness) does: its refcount moves to a side
/// table, and every retain and release takes the slow path.
@c public func fl_ref_weakly_held() -> UnsafeMutableRawPointer {
  let token = Token()
  let box = WeakBox()
  box.object = token
  weakBoxes.append(box)
  return Unmanaged.passRetained(token).toOpaque()
}
@c public func fl_ref_release(_ p: UnsafeMutableRawPointer) { Unmanaged<Token>.fromOpaque(p).release() }
@c public func fl_ref_retain(_ p: UnsafeMutableRawPointer) { _ = Unmanaged<Token>.fromOpaque(p).retain() }
@c public func fl_ref_new() -> UnsafeMutableRawPointer { Unmanaged.passRetained(Token()).toOpaque() }
/// Rust lends the object back for a call: borrowed, no retain.
@c public func fl_ref_use_guaranteed(_ p: UnsafeMutableRawPointer) -> Int {
  Unmanaged<Token>.fromOpaque(p)._withUnsafeGuaranteedRef { $0.hits }
}
/// The same through takeUnretainedValue (a strong reference for the call's length).
@c public func fl_ref_use_unretained(_ p: UnsafeMutableRawPointer) -> Int {
  let t = Unmanaged<Token>.fromOpaque(p).takeUnretainedValue()
  return t.hits
}
/// Rust gives its reference back to Swift (the +1 consumed).
@c public func fl_ref_take(_ p: UnsafeMutableRawPointer) { blackHole(Unmanaged<Token>.fromOpaque(p).takeRetainedValue()) }

// MARK: 10. Buffers

/// n stores to one field and loads of another through a raw pointer.
@c public func fl_buf_loop(_ p: UnsafeMutableRawPointer, _ n: Int) -> Float {
  var acc: Float = 0
  for i in 0..<n {
    p.storeBytes(of: Float(i), toByteOffset: 64, as: Float.self)
    acc += p.load(fromByteOffset: 128, as: Float.self)
  }
  return acc
}
@c public func fl_buf_alloc_swift(_ n: Int, _ touch: Bool) {
  let m = UnsafeMutableRawPointer.allocate(byteCount: n, alignment: 16)
  if touch { m.storeBytes(of: 1, as: UInt64.self) }
  blackHole(m)
  m.deallocate()
}
@c public func fl_buf_data(_ n: Int) { blackHole(Data(count: n)) }

// MARK: 11. Main actor

@c public func fl_main_async(_ ctx: UnsafeMutableRawPointer?, _ cb: fl_done) { DispatchQueue.main.async { cb(ctx, opaque(42)) } }
@c public func fl_main_sync() -> Int { DispatchQueue.main.sync { opaque(42) } }
@c public func fl_main_task(_ ctx: UnsafeMutableRawPointer?, _ cb: fl_done) { Task { @MainActor in cb(ctx, opaque(42)) } }
@c public func fl_main_task_immediate(_ ctx: UnsafeMutableRawPointer?, _ cb: fl_done) {
  Task.immediate { @MainActor in cb(ctx, opaque(42)) }
}
@c public func fl_main_run_from_task(_ ctx: UnsafeMutableRawPointer?, _ cb: fl_done) {
  Task {
    let v = await MainActor.run { opaque(42) }
    cb(ctx, v)
  }
}
@c public func fl_main_cfperform(_ ctx: UnsafeMutableRawPointer?, _ cb: fl_done) {
  let main = CFRunLoopGetMain()
  CFRunLoopPerformBlock(main, CFRunLoopMode.commonModes.rawValue) { cb(ctx, opaque(42)) }
  CFRunLoopWakeUp(main)
}
@c public func fl_run_main_loop() { CFRunLoopRun() }

@MainActor var mainCounter = 0
@c public func fl_on_main_assume(_ x: Int) -> Int {
  MainActor.assumeIsolated {
    mainCounter &+= x
    return mainCounter
  }
}
@c public func fl_on_main_is_main_thread(_ x: Int) -> Int { Thread.isMainThread ? x &+ 1 : 0 }

// MARK: 12. Errors

enum FlError: Error { case bad }
@inline(never) func untyped(_ fail: Bool, _ v: Int32) throws -> Int32 {
  if fail { throw FlError.bad }
  return v &+ 1
}
@inline(never) func typed(_ fail: Bool, _ v: Int32) throws(FlError) -> Int32 {
  if fail { throw FlError.bad }
  return v &+ 1
}
@inline(never) func coded(_ fail: Bool, _ v: Int32, _ code: inout Int32) -> Int32 {
  if fail { code = 1; return 0 }
  return v &+ 1
}
@c public func fl_err_untyped(_ fail: Bool, _ v: Int32, _ code: UnsafeMutablePointer<Int32>) -> Int32 {
  do { return try untyped(fail, v) } catch { code.pointee = error is FlError ? 1 : 2; return 0 }
}
@c public func fl_err_typed(_ fail: Bool, _ v: Int32, _ code: UnsafeMutablePointer<Int32>) -> Int32 {
  do { return try typed(fail, v) } catch { code.pointee = 1; return 0 }
}
@c public func fl_err_code(_ fail: Bool, _ v: Int32, _ code: UnsafeMutablePointer<Int32>) -> Int32 {
  coded(fail, v, &code.pointee)
}
