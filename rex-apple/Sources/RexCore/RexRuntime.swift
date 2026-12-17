import Foundation
import Synchronization
#if canImport(ExpoModulesCore)
// With Expo, `CodedError` and `Exception` are Expo's own.
import ExpoModulesCore
#endif

// MARK: - Modules

/// A class that `@RexModule` turns into a module that Rust calls through its vtable. Its Spec (`RexModuleSpec`,
/// expanded by `@RexSpec`) supplies the members Rust and JavaScript call and the events; `@RexModule` supplies the
/// instance's storage and registration.
#if canImport(ExpoModulesCore)
/// With Expo, a module is an Expo module.
public typealias _RexModuleBase = AnyModule
#else
public typealias _RexModuleBase = AnyObject
#endif

public protocol RexModule: _RexModuleBase, Sendable {
  /// The module name, the same as the JavaScript name of an Expo module (`_jsName`).
  static var _rexName: String { get }
  /// The table of C entry points that the module's `rex_apple_<Name>_vtable` symbol returns.
  static var _rexVTable: RexVTable { get }
  /// Creates the one instance of the module (see `RexRegistry`): `init()`, or for a subclass of Expo's `Module`,
  /// `init(_detached:)`, which needs no app context.
  static func _rexCreate() -> any RexModule
  /// The events of the module, which `@Event` sends through and both hosts listen to.
  var _rexEvents: RexEventDispatcher { get }
  /// The closures Rust installs into the module's Spec (`#[rex(installed)]`).
  var _rexInstalled: RexInstalledClosures { get }

  /// Called once, when the registry has created the instance. A subclass of Expo's `Module` doesn't get it from Rex:
  /// its `didCreate()` is Expo's hook, which Expo calls when an app context registers the module.
  func didCreate()

  /// Connects what the module needs once it exists: for a subclass of Expo's `Module`, its event dispatcher.
  func _rexConnect()

  /// Runs the listener hooks of an `observed` event (`<event>Observed()`, `<event>Unobserved()`) when the listeners
  /// of every host together start or stop. `@RexSpec` implements it.
  func _rexListening(event: String, _ isListening: Bool)
}

extension RexModule {
  public func didCreate() {}
  public func _rexConnect() {}
  public func _rexListening(event: String, _ isListening: Bool) {}
}

/// The protocol a Spec refines: a module declared in Rust (REX.md, section 6.4). `@RexSpec`, attached to the
/// generated protocol, implements its events and binds its members for Rust, JavaScript, and Bun and Node; the
/// implementing class is `@RexModule public final class X: XSpec`.
public protocol RexModuleSpec: RexModule {
  #if canImport(ExpoModulesCore)
  /// Binds the Spec's members into the module's JavaScript object (Expo's expansion of the requirements). The class's
  /// `_decorateModule` calls it before binding its own `@JS` members.
  @JavaScriptActor
  func _rexDecorateSpec(object: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws
  #endif
}

#if canImport(ExpoModulesCore)
extension RexModuleSpec {
  /// A Rust-only module binds nothing.
  @JavaScriptActor
  public func _rexDecorateSpec(object: borrowing JavaScriptObject, in runtime: JavaScriptRuntime) throws {}
}
#endif

extension RexModule {

  /// Whether the module is a subclass of Expo's `Module` (`BaseModule`).
  var _rexIsExpoModuleSubclass: Bool {
    #if canImport(ExpoModulesCore)
    return self is BaseModule
    #else
    return false
    #endif
  }
}

/// The registry that creates and owns the one instance of each module. Rust asks for an instance
/// through the module's vtable (`instance`), and the Expo adapter asks the same registry, so both
/// hosts get the instance that Rex created; neither JavaScript nor Expo ever creates one. Instances
/// live for the process, across JavaScript reloads.
public final class RexRegistry: Sendable {
  public static let shared = RexRegistry()

  private let instances = Mutex<[ObjectIdentifier: any RexModule]>([:])
  private let creations = Mutex<[ObjectIdentifier: Int]>([:])
  /// Held while a module is created, so each module's `init` runs once however many threads ask for it first.
  /// Recursive, so that an `init` may reach other modules on its own thread.
  private let creationLock = NSRecursiveLock()
  /// The modules whose `init` is running, to report a module that reaches itself while it initializes.
  private let creating = Mutex<Set<ObjectIdentifier>>([])

  /// The instance of `type`, created on first use. `init` runs exactly once: a thread that asks while another
  /// creates the module waits for that instance.
  public func instance<M: RexModule>(of type: M.Type) -> M {
    let id = ObjectIdentifier(type)
    if let existing = instances.withLock({ $0[id] }) {
      return existing as! M
    }
    return creationLock.withLock {
      if let existing = instances.withLock({ $0[id] }) {
        return existing as! M
      }
      let isCycle = creating.withLock { !$0.insert(id).inserted }
      precondition(!isCycle, "Rex: the module '\(M._rexName)' reaches itself while it initializes")
      defer { _ = creating.withLock { $0.remove(id) } }
      let created = M._rexCreate() as! M
      created._rexEvents.attach(owner: created)
      created._rexConnect()
      instances.withLock { $0[id] = created }
      creations.withLock { $0[id, default: 0] += 1 }
      if !created._rexIsExpoModuleSubclass {
        created.didCreate()
      }
      return created
    }
  }

  /// The instance of `type` if Rex has created it.
  public func existingInstance<M: RexModule>(of type: M.Type) -> M? {
    instances.withLock { $0[ObjectIdentifier(type)] } as? M
  }

  /// How many instances the registry has created, for tests that check nothing was created twice.
  public var creationCount: Int { creations.withLock { $0.values.reduce(0, +) } }

  /// How many instances of `type` the registry has created: one at most.
  public func creationCount<M: RexModule>(of type: M.Type) -> Int {
    creations.withLock { $0[ObjectIdentifier(type)] ?? 0 }
  }
}

/// The vtable of a module (REX.md, Appendix B), kept for the process. `@RexSpec` builds it from one
/// `@convention(c)` thunk per member of the Spec, each with the fingerprint the Spec pins, and one entry per event.
public final class RexVTable: @unchecked Sendable {
  /// One member of the table.
  public struct Member {
    public let name: String
    public let fingerprint: UInt64
    public let entry: UnsafeRawPointer?
    public let kind: Int32
    public let abi: Int32

    public init(_ name: String, fingerprint: UInt64, entry: UnsafeRawPointer?, kind: Int32, abi: Int32) {
      self.name = name
      self.fingerprint = fingerprint
      self.entry = entry
      self.kind = kind
      self.abi = abi
    }

    public static func function(_ name: String, _ fingerprint: UInt64, _ abi: Int32, _ entry: UnsafeRawPointer) -> Member {
      Member(name, fingerprint: fingerprint, entry: entry, kind: Int32(REX_MEMBER_FUNCTION), abi: abi)
    }

    public static func getter(_ name: String, _ fingerprint: UInt64, _ abi: Int32, _ entry: UnsafeRawPointer) -> Member {
      Member(name, fingerprint: fingerprint, entry: entry, kind: Int32(REX_MEMBER_GETTER), abi: abi)
    }

    public static func setter(_ name: String, _ fingerprint: UInt64, _ abi: Int32, _ entry: UnsafeRawPointer) -> Member {
      Member("set:" + name, fingerprint: fingerprint, entry: entry, kind: Int32(REX_MEMBER_SETTER), abi: abi)
    }

    public static func event(_ name: String, _ fingerprint: UInt64) -> Member {
      Member(name, fingerprint: fingerprint, entry: nil, kind: Int32(REX_MEMBER_EVENT), abi: 0)
    }
  }

  public let table: UnsafeMutablePointer<rex_vtable>
  public let members: [Member]

  public init(
    instance: @convention(c) () -> UnsafeRawPointer?,
    members: [Member]
  ) {
    self.members = members
    let storage = UnsafeMutablePointer<rex_member>.allocate(capacity: Swift.max(members.count, 1))
    for (index, member) in members.enumerated() {
      storage.advanced(by: index).initialize(
        to: rex_member(
          name: UnsafePointer(strdup(member.name)!),
          fingerprint: member.fingerprint,
          entry: member.entry,
          kind: UInt32(member.kind),
          abi: UInt32(member.abi)
        )
      )
    }
    table = .allocate(capacity: 1)
    table.initialize(
      to: rex_vtable(
        abi_version: UInt32(REX_VTABLE_ABI_VERSION),
        count: UInt32(members.count),
        instance: instance,
        members: UnsafePointer(storage)
      )
    )
  }

  public var pointer: UnsafeRawPointer { UnsafeRawPointer(table) }

  /// The thunk of the member named `name` (`set:<name>` for a setter), for tests that call through the table as Rust
  /// does.
  public func entry(_ name: String) -> UnsafeRawPointer? {
    members.first { $0.name == name && $0.kind != Int32(REX_MEMBER_EVENT) }?.entry
  }

  /// The instance the table's `instance` function returns.
  public var instance: UnsafeRawPointer { table.pointee.instance()! }
}

@inlinable
public func _rexInstancePointer<M: RexModule>(_ type: M.Type) -> UnsafeRawPointer {
  UnsafeRawPointer(Unmanaged.passUnretained(RexRegistry.shared.instance(of: type)).toOpaque())
}

@inlinable
public func _rexSelf<M: RexModule>(_ pointer: UnsafeRawPointer, as type: M.Type) -> M {
  Unmanaged<M>.fromOpaque(pointer).takeUnretainedValue()
}

// MARK: - Errors

/// A declared error whose associated values use the Rex binary codec.
public protocol RexErrorFields: CodedError {
  func rexEncodeErrorFields(into writer: inout RexWriter)
}

/// Writes a thrown error as Rust's `RexError`: its code and its message. An Expo `Exception` or any
/// `CodedError` keeps its code, as JavaScript receives it.
public func _rexEncodeError(_ error: any Error, into writer: inout RexWriter) {
  if let coded = error as? any CodedError {
    coded.code.rexEncode(into: &writer)
    _rexErrorMessage(coded).rexEncode(into: &writer)
    (coded as? any RexErrorFields)?.rexEncodeErrorFields(into: &writer)
  } else if error is CancellationError {
    "ERR_CANCELLED".rexEncode(into: &writer)
    "The task was cancelled".rexEncode(into: &writer)
  } else if case .coded(let code, let message) = error as? RexDecodeError {
    code.rexEncode(into: &writer)
    message.rexEncode(into: &writer)
  } else if let decode = error as? RexDecodeError {
    "ERR_REX_DECODE".rexEncode(into: &writer)
    decode.description.rexEncode(into: &writer)
  } else {
    "ERR_UNKNOWN".rexEncode(into: &writer)
    String(describing: error).rexEncode(into: &writer)
  }
}

private func _rexErrorMessage(_ error: any CodedError) -> String {
  if let exception = error as? Exception {
    return exception.message
  }
  return error.description
}

// MARK: - Call thunks

/// The body of a buffer thunk: runs `body`, writes its result or its error into `out`, and returns
/// the status. `body` decodes the arguments itself, from the reader it creates.
@inlinable
public func _rexCall<R: RexEncodable>(
  _ out: UnsafeMutablePointer<rex_buf>,
  _ body: () throws -> R
) -> Int32 {
  do {
    let result = try body()
    var writer = RexWriter()
    result.rexEncode(into: &writer)
    writer.finish(into: out)
    return Int32(REX_OK)
  } catch {
    var writer = RexWriter()
    _rexEncodeError(error, into: &writer)
    writer.finish(into: out)
    return error is RexDecodeError ? Int32(REX_DECODE_ERROR) : Int32(REX_ERROR)
  }
}

/// A scalar the direct convention passes as a C value, with the zero a failed call returns.
public protocol _RexDirectValue {
  static var _rexZero: Self { get }
}

extension Bool: _RexDirectValue { @inlinable public static var _rexZero: Bool { false } }
extension Int: _RexDirectValue { @inlinable public static var _rexZero: Int { 0 } }
extension Int8: _RexDirectValue { @inlinable public static var _rexZero: Int8 { 0 } }
extension Int16: _RexDirectValue { @inlinable public static var _rexZero: Int16 { 0 } }
extension Int32: _RexDirectValue { @inlinable public static var _rexZero: Int32 { 0 } }
extension Int64: _RexDirectValue { @inlinable public static var _rexZero: Int64 { 0 } }
extension UInt: _RexDirectValue { @inlinable public static var _rexZero: UInt { 0 } }
extension UInt8: _RexDirectValue { @inlinable public static var _rexZero: UInt8 { 0 } }
extension UInt16: _RexDirectValue { @inlinable public static var _rexZero: UInt16 { 0 } }
extension UInt32: _RexDirectValue { @inlinable public static var _rexZero: UInt32 { 0 } }
extension UInt64: _RexDirectValue { @inlinable public static var _rexZero: UInt64 { 0 } }
extension Float: _RexDirectValue { @inlinable public static var _rexZero: Float { 0 } }
extension Double: _RexDirectValue { @inlinable public static var _rexZero: Double { 0 } }

/// The body of a direct thunk: the result, or on failure zero with the error written into `error` (REX.md, Appendix B).
@inlinable @inline(__always)
public func _rexDirect<R: _RexDirectValue>(_ out: UnsafeMutablePointer<rex_buf>, _ body: () throws -> R) -> R {
  do {
    return try body()
  } catch {
    _rexDirectFailed(error, into: out)
    return R._rexZero
  }
}

/// `_rexDirect` for a member that returns nothing.
@inlinable @inline(__always)
public func _rexDirect(_ out: UnsafeMutablePointer<rex_buf>, _ body: () throws -> Void) {
  do {
    try body()
  } catch {
    _rexDirectFailed(error, into: out)
  }
}

/// Writes the error of a failed direct call, as the buffer convention encodes one.
@inline(never)
public func _rexDirectFailed(_ error: any Error, into out: UnsafeMutablePointer<rex_buf>) {
  var writer = RexWriter()
  _rexEncodeError(error, into: &writer)
  writer.finish(into: out)
}

/// The handle of a running async call, which Rust cancels when it drops the future.
public final class RexTaskHandle: @unchecked Sendable {
  let task: Task<Void, Never>

  init(task: Task<Void, Never>) {
    self.task = task
  }
}

/// Starts an async call. The completion runs exactly once, on the thread that finishes the task,
/// with REX_OK and the encoded result, REX_ERROR and the encoded error, or REX_CANCELLED. Returns a
/// retained handle for `rex_apple_task_cancel` and `rex_apple_task_release`.
public func _rexStartAsync<R: RexEncodable & Sendable>(
  context: UnsafeMutableRawPointer?,
  complete: rex_complete_fn,
  _ body: @escaping @Sendable () async throws -> R
) -> UnsafeMutableRawPointer {
  let completion = RexCompletion(context: context, complete: complete)
  let task = Task {
    var writer = RexWriter()
    let status: Int32
    do {
      let result = try await body()
      try Task.checkCancellation()
      result.rexEncode(into: &writer)
      status = Int32(REX_OK)
    } catch {
      _rexEncodeError(error, into: &writer)
      status = Task.isCancelled || error is CancellationError ? Int32(REX_CANCELLED) : Int32(REX_ERROR)
    }
    var out = rex_buf(ptr: nil, len: 0, cap: 0)
    writer.finish(into: &out)
    completion.complete(completion.context, status, out.ptr, out.len)
    free(out.ptr)
  }
  return Unmanaged.passRetained(RexTaskHandle(task: task)).toOpaque()
}

/// `_rexStartAsync` for a member isolated to the main actor: the task starts on the main actor, with no job on the
/// global executor first. From the main thread (macOS and iOS 26 and later) the body starts at once, on the caller's
/// stack, and runs until it first suspends; from another thread it is one job on the main queue.
public func _rexStartAsyncOnMain<R: RexEncodable & Sendable>(
  context: UnsafeMutableRawPointer?,
  complete: rex_complete_fn,
  _ body: @escaping @MainActor @Sendable () async throws -> R
) -> UnsafeMutableRawPointer {
  let completion = RexCompletion(context: context, complete: complete)
  let task: Task<Void, Never>
  if #available(macOS 26, iOS 26, tvOS 26, watchOS 26, visionOS 26, *) {
    task = Task.immediate { @MainActor in await _rexFinish(completion, body) }
  } else {
    task = Task { @MainActor in await _rexFinish(completion, body) }
  }
  return Unmanaged.passRetained(RexTaskHandle(task: task)).toOpaque()
}

@MainActor
private func _rexFinish<R: RexEncodable & Sendable>(
  _ completion: RexCompletion, _ body: @MainActor @Sendable () async throws -> R
) async {
  var writer = RexWriter()
  let status: Int32
  do {
    let result = try await body()
    try Task.checkCancellation()
    result.rexEncode(into: &writer)
    status = Int32(REX_OK)
  } catch {
    _rexEncodeError(error, into: &writer)
    status = Task.isCancelled || error is CancellationError ? Int32(REX_CANCELLED) : Int32(REX_ERROR)
  }
  var out = rex_buf(ptr: nil, len: 0, cap: 0)
  writer.finish(into: &out)
  completion.complete(completion.context, status, out.ptr, out.len)
  free(out.ptr)
}

/// A synchronous member isolated to the main actor, called from Rust or JavaScript: it runs at once when the
/// caller is on the main thread (Bun and Node call from it), and otherwise fails naming the member, since a
/// blocking hop to the main thread could deadlock. Its async form, which Rust's generated API offers too, works
/// from any thread.
public func _rexOnMain<R>(_ member: StaticString, _ body: @MainActor () throws -> R) throws -> R {
  guard Thread.isMainThread else {
    throw RexMainThreadError(member: "\(member)")
  }
  // `MainActor.assumeIsolated`, without its `Sendable` bound on the result: the result stays on this (the main) thread.
  return try withoutActuallyEscaping(body) { body in
    try unsafeBitCast(body, to: (() throws -> R).self)()
  }
}

/// Carries a sync `@MainActor` member's receiver and arguments into the closure `_rexOnMain` runs at once on the
/// calling (main) thread, so they never cross threads.
public struct _RexUnchecked<Value>: @unchecked Sendable {
  public let value: Value
  @inlinable public init(_ value: Value) { self.value = value }
  /// The value, handed over: the box held the only reference the caller keeps.
  @inlinable public func take() -> sending Value {
    nonisolated(unsafe) let value = value
    return value
  }
}

/// An async member's platform-object result leaves its task in the box (Expo's `SharedRef` isn't `Sendable`), encoded
/// as the value itself.
extension _RexUnchecked: RexEncodable where Value: RexEncodable {
  @inlinable
  public func rexEncode(into writer: inout RexWriter) {
    value.rexEncode(into: &writer)
  }
}

/// See `_rexOnMain`.
public struct RexMainThreadError: CodedError, Sendable {
  public let member: String
  public var code: String { "ERR_REX_NOT_MAIN_THREAD" }
  public var description: String {
    "'\(member)' is @MainActor and synchronous, so it runs only when called from the main thread; await its async form instead"
  }
}

/// Thrown when reading an installed closure property (`#[rex(installed)]`) before Rust has installed it.
public struct RexNotInstalledError: CodedError, Sendable {
  public let module: String
  public let member: String
  public var code: String { "ERR_REX_NOT_INSTALLED" }
  public var description: String {
    "'\(module).\(member)' is not installed: Rust has not installed its closures yet"
  }
}

private protocol _RexInstalledBox: AnyObject, Sendable {}

private final class _RexInstalledSlot<T: Sendable>: _RexInstalledBox {
  let value: T
  init(_ value: T) { self.value = value }
}

/// Stores closures Rust installs into a module's Spec (`#[rex(installed)]`).
public final class RexInstalledClosures: Sendable {
  public let module: String
  private let slots = Mutex<[(any _RexInstalledBox)?]>([])

  public init(module: String) {
    self.module = module
  }

  public func set<T: Sendable>(_ index: Int, _ value: T) {
    let box: any _RexInstalledBox = _RexInstalledSlot(value)
    // Release any replaced box outside the lock so a Rust `Drop` cannot deadlock on this mutex.
    let previous: (any _RexInstalledBox)? = slots.withLock { slots in
      if slots.count <= index {
        slots.append(contentsOf: repeatElement(nil, count: index - slots.count + 1))
      }
      let old = slots[index]
      slots[index] = box
      return old
    }
    _ = previous
  }

  public func get<T: Sendable>(_ index: Int, as type: T.Type = T.self) -> T? {
    let box = slots.withLock { slots -> (any _RexInstalledBox)? in
      guard index < slots.count else { return nil }
      return slots[index]
    }
    return (box as? _RexInstalledSlot<T>)?.value
  }

  public func require<T: Sendable>(_ index: Int, member: String, as type: T.Type = T.self) throws -> T {
    if let value: T = get(index, as: type) {
      return value
    }
    throw RexNotInstalledError(module: module, member: member)
  }
}

@c(rex_apple_task_cancel)
public func rex_apple_task_cancel(_ handle: UnsafeMutableRawPointer) {
  Unmanaged<RexTaskHandle>.fromOpaque(handle).takeUnretainedValue().task.cancel()
}

@c(rex_apple_task_release)
public func rex_apple_task_release(_ handle: UnsafeMutableRawPointer) {
  Unmanaged<RexTaskHandle>.fromOpaque(handle).release()
}

@c(rex_apple_buf_free)
public func rex_apple_buf_free(_ pointer: UnsafeMutablePointer<UInt8>?) {
  free(pointer)
}

// MARK: - Events

/// The listeners of a module's events. A Spec's emit functions send through it (`@RexSpec`
/// implements each as `_rexEvents._emit`), and it delivers each event to
/// the Rust subscribers and, when Expo is linked, to JavaScript.
///
/// It keeps the one listener count per event that decides the module's hooks: the first listener
/// from either host calls the Spec's `<event>Observed()`, and the last one to leave its
/// `<event>Unobserved()` (through `_rexListening`). JavaScript's listeners are reported into it by the Expo adapter;
/// Expo never calls the module's hooks directly.
public final class RexEventDispatcher: @unchecked Sendable {
  /// A Rust listener. Delivery runs outside the dispatcher's lock (a listener may subscribe, unsubscribe or emit),
  /// so a delivery on one thread can overlap `unsubscribe` on another. The listener's own lock decides the order: no
  /// delivery starts once `unsubscribe` has marked it removed, and its context is dropped only when no delivery is
  /// running any more, by whichever of the two finishes last. Dropping it under a running delivery would free the
  /// Rust closure that delivery is calling.
  final class Subscriber: @unchecked Sendable {
    let token: UInt64
    let context: UnsafeMutableRawPointer?
    let callback: rex_event_fn
    let drop: rex_drop_fn?
    private let state = NSLock()
    private var running = 0
    private var removed = false

    init(token: UInt64, context: UnsafeMutableRawPointer?, callback: rex_event_fn, drop: rex_drop_fn?) {
      self.token = token
      self.context = context
      self.callback = callback
      self.drop = drop
    }

    func deliver(_ bytes: UnsafeMutablePointer<UInt8>?, _ count: Int) {
      let starts = state.withLock { () -> Bool in
        if removed { return false }
        running += 1
        return true
      }
      guard starts else { return }
      callback(context, bytes, count)
      let dropsNow = state.withLock { () -> Bool in
        running -= 1
        return removed && running == 0
      }
      if dropsNow { drop?(context) }
    }

    /// Marks the listener removed; drops its context now, or after the deliveries running now end.
    func remove() {
      let dropsNow = state.withLock { () -> Bool in
        removed = true
        return running == 0
      }
      if dropsNow { drop?(context) }
    }
  }

  struct Counts {
    var rust = 0
    var javaScript = 0
    var total: Int { rust + javaScript }
  }

  public let module: String
  /// Runs the listening hooks when the listeners of both hosts together start or stop. It calls the owner's
  /// `_rexListening(event:_:)`; a subclass of Expo's `Module` also runs its
  /// `OnStartObserving` and `OnStopObserving` definitions (`_rexConnectExpoEvents`).
  var hookRunner: (@Sendable (_ event: String, _ isListening: Bool) -> Void)?
  /// Serializes the listener changes with their hooks, so a start is never reported after the stop
  /// that follows it. Recursive, so that a hook may emit an event or subscribe.
  private let lock = NSRecursiveLock()
  private var subscribers: [String: [Subscriber]] = [:]
  private var counts: [String: Counts] = [:]
  private var nextToken: UInt64 = 1
  private weak var owner: (any RexModule)?

  #if canImport(ExpoModulesCore)
  /// The dispatcher of the Expo adapter that is bound to the current JavaScript runtime, if any.
  var javaScriptSink: AnyObject?
  let javaScriptSinkLock = NSLock()
  #endif

  public init(module: String) {
    self.module = module
  }

  func attach(owner: any RexModule) {
    lock.withLock { self.owner = owner }
  }

  /// Adds a Rust listener. Returns its token for `unsubscribe`.
  public func subscribe(
    event: String,
    context: UnsafeMutableRawPointer?,
    callback: rex_event_fn,
    drop: rex_drop_fn?
  ) -> UInt64 {
    lock.withLock {
      let token = nextToken
      nextToken += 1
      subscribers[event, default: []].append(
        Subscriber(token: token, context: context, callback: callback, drop: drop)
      )
      change(event: event) { $0.rust += 1 }
      return token
    }
  }

  public func unsubscribe(token: UInt64) {
    lock.withLock {
      for (event, list) in subscribers {
        guard let index = list.firstIndex(where: { $0.token == token }) else { continue }
        let removed = subscribers[event]!.remove(at: index)
        change(event: event) { $0.rust -= 1 }
        removed.remove()
        return
      }
    }
  }

  /// Reports a change of JavaScript's listeners: the Expo adapter calls it from Expo's
  /// `didStartListening(event:)` and `didStopListening(event:)`. With `runsHooks` false the caller runs the hooks
  /// itself when this returns true: the listeners of both hosts together started or stopped.
  @discardableResult
  public func javaScriptListening(event: String, _ isListening: Bool, runsHooks: Bool = true) -> Bool {
    lock.withLock {
      change(event: event, runsHooks: runsHooks) { $0.javaScript += isListening ? 1 : -1 }
    }
  }

  /// The listener counts of an event, for tests.
  public func listenerCounts(event: String) -> (rust: Int, javaScript: Int) {
    lock.withLock {
      let counts = counts[event] ?? Counts()
      return (counts.rust, counts.javaScript)
    }
  }

  @discardableResult
  private func change(event: String, runsHooks: Bool = true, _ update: (inout Counts) -> Void) -> Bool {
    var entry = counts[event] ?? Counts()
    let before = entry.total
    update(&entry)
    precondition(entry.rust >= 0 && entry.javaScript >= 0, "Rex: unbalanced listeners of '\(event)'")
    counts[event] = entry
    let started = before == 0 && entry.total > 0
    let stopped = before > 0 && entry.total == 0
    guard started || stopped else { return false }
    // The Spec's hooks run here in every case; with `runsHooks` false the caller runs Expo's own.
    owner?._rexListening(event: event, started)
    if runsHooks { hookRunner?(event, started) }
    return true
  }

  /// Sends an encoded event to the Rust listeners, on the calling thread.
  func deliverToRust(_ event: String, encode: (inout RexWriter) -> Void) {
    let targets = lock.withLock { subscribers[event] ?? [] }
    guard !targets.isEmpty else { return }
    // A platform object in the payload is lent: the caller holds it until every listener has run.
    var writer = RexWriter(handles: .lent)
    encode(&writer)
    var out = rex_buf(ptr: nil, len: 0, cap: 0)
    writer.finish(into: &out)
    for subscriber in targets {
      subscriber.deliver(out.ptr, out.len)
    }
    free(out.ptr)
  }

  // The emit functions of a Spec's events (`@RexSpec`) call these.

  /// Sends an event without a payload to Rust and JavaScript.
  public func _emit(_ event: String) {
    deliverToRust(event) { _ in }
    _dispatchToJavaScript(event)
  }

  /// Sends an event to Rust and JavaScript. The payload is the emit function's argument, which JavaScript's dispatcher
  /// takes over: the caller handed it to the event.
  public func _emit<Payload: RexEncodable & _RexJavaScriptPayload>(_ event: String, _ payload: Payload) {
    deliverToRust(event) { payload.rexEncode(into: &$0) }
    _dispatchToJavaScript(event, _RexUnchecked(payload).take())
  }

  /// Sends a Rust-only event (`rs`) without a payload.
  public func _emitToRust(_ event: String) {
    deliverToRust(event) { _ in }
  }

  /// Sends a Rust-only event (`rs`).
  public func _emitToRust<Payload: RexEncodable>(_ event: String, _ payload: Payload) {
    deliverToRust(event) { payload.rexEncode(into: &$0) }
  }

}

// MARK: - C entry points shared by every module

@c(rex_apple_event_subscribe)
public func rex_apple_event_subscribe(
  _ instance: UnsafeRawPointer,
  _ name: UnsafePointer<UInt8>,
  _ nameLength: Int,
  _ context: UnsafeMutableRawPointer?,
  _ callback: rex_event_fn,
  _ drop: rex_drop_fn?
) -> UInt64 {
  let module = Unmanaged<AnyObject>.fromOpaque(instance).takeUnretainedValue() as! any RexModule
  let event = String(decoding: UnsafeBufferPointer(start: name, count: nameLength), as: UTF8.self)
  return module._rexEvents.subscribe(event: event, context: context, callback: callback, drop: drop)
}

@c(rex_apple_event_unsubscribe)
public func rex_apple_event_unsubscribe(_ instance: UnsafeRawPointer, _ token: UInt64) {
  let module = Unmanaged<AnyObject>.fromOpaque(instance).takeUnretainedValue() as! any RexModule
  module._rexEvents.unsubscribe(token: token)
}

/// Rust's completion callback and its context, which the task calls exactly once from whichever
/// thread finishes it. Rust's context is thread-safe (an `Arc`), hence `@unchecked`.
struct RexCompletion: @unchecked Sendable {
  let context: UnsafeMutableRawPointer?
  let complete: rex_complete_fn
}
