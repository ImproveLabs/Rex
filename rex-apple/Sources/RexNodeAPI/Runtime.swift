// The runtime of the Node half (spike/node-host). A library whose modules are built with RexNodeAPI is
// itself a Node-API add-on: `require("libX.dylib")` (or the same file named `X.node`) runs
// `napi_register_module_v1` below, whose `module(className, signature?)` finds the function
// `@RexModule` generated for that class (`rex_node_<Class>_definition`, see RexNodeMacros.swift in
// RexMacrosCore) and builds the module's JavaScript object from it: one Node-API function per member,
// each converting its arguments by their static Swift types (Values.swift), calling the member, and
// converting the result. This is the design of Expo's `_decorateModule` over JSI.
//
// - async members return promises; the Swift task runs on the global executor, and its result is
//   converted on the JavaScript thread, which it reaches through one thread-safe function per
//   environment (a mailbox drained in batches);
// - a trailing `{ signal }` cancels: the promise rejects at once with the signal's reason, and the
//   task is cancelled;
// - events are subscribed in Rex's `RexEventDispatcher` while JavaScript has listeners; the payload is
//   decoded from Rex's bytes by its static type on the sending thread and converted on the JavaScript
//   thread;
// - nothing keeps the event loop alive but pending calls and subscriptions.
//
// The JavaScript contract (descriptor, `init`, `unsubscribe`, `stats`) is the one `hosts/node/src/index.ts`
// uses for the table host, so the same TypeScript runtime and tests serve both.

import RexCNodeAPI
import Foundation
import RexCore
import Synchronization

// MARK: - What the generated code builds

/// A JavaScript value to make later, on the JavaScript thread, from a Swift value made on any thread.
public struct RexNodeValue: Sendable {
  @usableFromInline let make: @Sendable (OpaquePointer) throws(RexNodeError) -> OpaquePointer

  @inlinable
  public init<T: RexNodeRepresentable & Sendable>(_ value: T) {
    make = { env throws(RexNodeError) in try value._rexNodeEncode(env) }
  }

  @usableFromInline
  init(make: @escaping @Sendable (OpaquePointer) throws(RexNodeError) -> OpaquePointer) {
    self.make = make
  }

  public static let undefined = RexNodeValue { env throws(RexNodeError) in
    var value: OpaquePointer?
    napi_get_undefined(env, &value)
    return value!
  }
}

/// The body of an async member, once its arguments are converted.
public typealias RexNodeOperation = @Sendable () async throws -> RexNodeValue

/// The body of a `@MainActor` async member: its task starts on the main actor, with no hop through the global
/// executor first.
public typealias RexNodeMainOperation = @MainActor @Sendable () async throws -> RexNodeValue

/// How an async call's task starts.
enum RexNodeStart {
  case global(RexNodeOperation)
  case main(RexNodeMainOperation)
}

/// A result that JavaScript can't represent (an Int beyond 2^53): the member's call fails with it, as in Expo.
public struct RexNodeResultError: CodedError, Sendable {
  public let code: String
  public let description: String

  @inlinable
  public init(code: String, description: String) {
    self.code = code
    self.description = description
  }
}

/// The arguments of one call, for the generated code.
public struct RexNodeArguments {
  public let env: OpaquePointer
  @usableFromInline let values: UnsafeBufferPointer<OpaquePointer?>
  @usableFromInline let member: StaticString

  @usableFromInline
  init(env: OpaquePointer, values: UnsafeBufferPointer<OpaquePointer?>, member: StaticString) {
    self.env = env
    self.values = values
    self.member = member
  }

  /// Argument `index` as a `T`; a missing one is `undefined`, which only an optional accepts.
  @inlinable
  public func decode<T: RexNodeRepresentable>(_ index: Int, _ name: StaticString, _ type: T.Type) throws(RexNodeError) -> T {
    let value: OpaquePointer
    if index < values.count, let given = values[index] {
      value = given
    } else {
      var undefined: OpaquePointer?
      napi_get_undefined(env, &undefined)
      value = undefined!
    }
    do {
      return try T._rexNodeDecode(value, env)
    } catch {
      throw error.at("argument '\(name)' of \(member)")
    }
  }

  /// The result of a synchronous member or getter.
  @inlinable
  public func encode<T: RexNodeRepresentable>(_ value: T) throws -> OpaquePointer {
    do {
      return try value._rexNodeEncode(env)
    } catch {
      if error.kind == .pending { throw error }
      throw RexNodeResultError(code: error.code, description: error.message)
    }
  }

  /// The result of a member that returns nothing.
  @inlinable
  public var undefined: OpaquePointer {
    var value: OpaquePointer?
    napi_get_undefined(env, &value)
    return value!
  }
}

/// One `@Rex` member: its JavaScript name, how many arguments it takes, and its generated body.
public struct RexNodeMember: Sendable {
  public typealias Body = @Sendable (borrowing RexNodeArguments) throws -> OpaquePointer
  public typealias AsyncBody = @Sendable (borrowing RexNodeArguments) throws -> RexNodeOperation
  public typealias MainAsyncBody = @Sendable (borrowing RexNodeArguments) throws -> RexNodeMainOperation

  enum Kind: Sendable {
    case function(Body)
    case getter(Body)
    case async(AsyncBody)
    case asyncOnMain(MainAsyncBody)
  }

  let name: StaticString
  let required: Int
  let parameters: Int
  let kind: Kind

  public static func function(_ name: StaticString, required: Int, parameters: Int, _ body: @escaping Body) -> RexNodeMember {
    RexNodeMember(name: name, required: required, parameters: parameters, kind: .function(body))
  }

  public static func getter(_ name: StaticString, _ body: @escaping Body) -> RexNodeMember {
    RexNodeMember(name: name, required: 0, parameters: 0, kind: .getter(body))
  }

  public static func async(_ name: StaticString, required: Int, parameters: Int, _ body: @escaping AsyncBody) -> RexNodeMember {
    RexNodeMember(name: name, required: required, parameters: parameters, kind: .async(body))
  }

  /// An async member isolated to the main actor: its task starts there (see `callAsync`).
  public static func asyncOnMain(_ name: StaticString, required: Int, parameters: Int, _ body: @escaping MainAsyncBody) -> RexNodeMember {
    RexNodeMember(name: name, required: required, parameters: parameters, kind: .asyncOnMain(body))
  }
}

/// One `@Event`: its name, and how its payload goes from Rex's bytes to a JavaScript value.
public struct RexNodeEvent: Sendable {
  let name: String
  /// Runs on the sending thread. nil when the bytes don't decode (reported in JavaScript).
  let payload: (@Sendable (UnsafePointer<UInt8>?, Int) -> Result<RexNodeValue, RexDecodeError>)?

  public static func payload<T: RexDecodable & RexNodeRepresentable & Sendable>(_ name: String, _ type: T.Type) -> RexNodeEvent {
    RexNodeEvent(name: name) { pointer, count in
      var reader = RexReader(UnsafeRawPointer(pointer), count)
      do throws(RexDecodeError) {
        return .success(RexNodeValue(try T(rexFrom: &reader)))
      } catch {
        return .failure(error)
      }
    }
  }

  public static func bare(_ name: String) -> RexNodeEvent {
    RexNodeEvent(name: name, payload: nil)
  }
}

/// A module's Node half: made once per process by the generated `rex_node_<Class>_definition`.
public final class RexNodeDefinition: Sendable {
  let name: String
  let className: String
  let signature: String
  let dispatcher: RexEventDispatcher
  let events: [RexNodeEvent]
  let members: [MemberBox]

  public init(
    name: String, className: String, vtable: UnsafeRawPointer, dispatcher: RexEventDispatcher,
    events: [RexNodeEvent], members: [RexNodeMember]
  ) {
    self.name = name
    self.className = className
    self.signature = String(cString: vtable.assumingMemoryBound(to: rex_vtable.self).pointee.signature)
    self.dispatcher = dispatcher
    self.events = events
    self.members = members.map { MemberBox($0, module: name) }
  }

  private static let made = Mutex<[ObjectIdentifier: RexNodeDefinition]>([:])

  /// The definition of `type`, made on first use with its one instance (`RexRegistry`), and kept for
  /// the life of the process, as the functions that point at it are.
  public static func of<M: RexModule>(_ type: M.Type, _ make: (M) -> RexNodeDefinition) -> UnsafeRawPointer {
    if let existing = made.withLock({ $0[ObjectIdentifier(type)] }) {
      return UnsafeRawPointer(Unmanaged.passUnretained(existing).toOpaque())
    }
    let module = _rexSelf(_rexInstancePointer(type), as: type)
    let definition = make(module)
    let kept = made.withLock { made in
      if let existing = made[ObjectIdentifier(type)] { return existing }
      made[ObjectIdentifier(type)] = definition
      return definition
    }
    return UnsafeRawPointer(Unmanaged.passUnretained(kept).toOpaque())
  }
}

final class MemberBox: Sendable {
  let member: RexNodeMember
  let module: String
  let label: String

  init(_ member: RexNodeMember, module: String) {
    self.member = member
    self.module = module
    self.label = member.name.description
  }
}

// MARK: - Mailbox

struct Failure: Sendable {
  let code: String
  let message: String

  init(code: String, message: String) {
    self.code = code
    self.message = message
  }

  /// A thrown Swift error as Expo shows it: an `Exception` or any `CodedError` keeps its code.
  init(_ error: any Error) {
    if let coded = error as? any CodedError {
      self.init(code: coded.code, message: (coded as? Exception)?.message ?? coded.description)
    } else if error is CancellationError {
      self.init(code: "ERR_CANCELLED", message: "The task was cancelled")
    } else if let decode = error as? RexDecodeError {
      self.init(code: "ERR_REX_DECODE", message: decode.description)
    } else {
      self.init(code: "ERR_UNKNOWN", message: String(describing: error))
    }
  }
}

enum Message: Sendable {
  case complete(call: UInt64, Result<RexNodeValue, FailureBox>)
  case event(subscription: UInt64, payload: Result<RexNodeValue, RexDecodeError>?)
}

struct FailureBox: Error, Sendable {
  let failure: Failure
}

/// The queue of one environment. Any thread posts; the JavaScript thread drains the whole queue in one
/// thread-safe-function call, so a burst of events costs one wake-up.
final class Mailbox: @unchecked Sendable {
  struct State {
    var queue: [Message] = []
    var scheduled = false
    var closed = false
  }

  let state = Mutex(State())
  /// Set once, before the mailbox is shared.
  nonisolated(unsafe) var function: napi_threadsafe_function?

  func post(_ message: Message) {
    state.withLock { state in
      if state.closed { return }
      state.queue.append(message)
      if !state.scheduled {
        state.scheduled = true
        napi_call_threadsafe_function(function, nil, napi_tsfn_nonblocking)
      }
    }
  }
}

/// Event subscriptions by id: Rex's context for a callback is the id, never a pointer, so a delivery that
/// races an unsubscription finds nothing and does nothing.
private struct Sink {
  let mailbox: Mailbox
  let event: RexNodeEvent
}

private let sinks = Mutex<[UInt64: Sink]>([:])
private let nextSubscription = Atomic<UInt64>(1)

private let onEvent: rex_event_fn = { context, pointer, length in
  let id = UInt64(UInt(bitPattern: context))
  guard let sink = sinks.withLock({ $0[id] }) else { return }
  sink.mailbox.post(.event(subscription: id, payload: sink.event.payload?(pointer, length)))
}

// MARK: - Host (one per JavaScript environment)

struct Pending {
  /// nil once JavaScript aborted the call.
  var deferred: napi_deferred?
  let task: Task<Void, Never>
  let member: MemberBox
  var abortCleanup: napi_ref?
}

struct Subscription {
  let definition: RexNodeDefinition
  var token: UInt64
  let target: napi_ref
}

final class Host {
  let mailbox = Mailbox()
  var alive = 0
  var nextCall: UInt64 = 0
  var pending: [UInt64: Pending] = [:]
  var subscriptions: [UInt64: Subscription] = [:]
  var descriptors: [String: napi_ref] = [:]
  var dispatch: napi_ref?
  var onAbort: napi_ref?
  var closed = false
  var callsCompleted: UInt64 = 0
  var eventsDelivered: UInt64 = 0

  func retain(_ env: OpaquePointer) {
    alive += 1
    if alive == 1 { napi_ref_threadsafe_function(env, mailbox.function) }
  }

  func release(_ env: OpaquePointer) {
    alive -= 1
    if alive == 0 { napi_unref_threadsafe_function(env, mailbox.function) }
  }
}

@inline(__always)
private func host(_ env: OpaquePointer) -> Host {
  var data: UnsafeMutableRawPointer?
  napi_get_instance_data(env, &data)
  return Unmanaged<Host>.fromOpaque(data!).takeUnretainedValue()
}

// MARK: - JavaScript helpers

private func string(_ env: OpaquePointer, _ text: String) throws(RexNodeError) -> OpaquePointer {
  try text._rexNodeEncode(env)
}

private func newObject(_ env: OpaquePointer) throws(RexNodeError) -> OpaquePointer {
  var value: OpaquePointer?
  try made(env, napi_create_object(env, &value))
  return value!
}

private func set(_ env: OpaquePointer, _ object: OpaquePointer, _ name: String, _ value: OpaquePointer) throws(RexNodeError) {
  try made(env, napi_set_named_property(env, object, name, value))
}

private func get(_ env: OpaquePointer, _ object: OpaquePointer, _ name: String) throws(RexNodeError) -> OpaquePointer {
  var value: OpaquePointer?
  try made(env, napi_get_named_property(env, object, name, &value))
  return value!
}

private func undefinedValue(_ env: OpaquePointer) -> OpaquePointer {
  var value: OpaquePointer?
  napi_get_undefined(env, &value)
  return value!
}

private func reference(_ env: OpaquePointer, _ value: OpaquePointer) throws(RexNodeError) -> napi_ref {
  var ref: napi_ref?
  try made(env, napi_create_reference(env, value, 1, &ref))
  return ref!
}

private func dereference(_ env: OpaquePointer, _ ref: napi_ref) throws(RexNodeError) -> OpaquePointer {
  var value: OpaquePointer?
  try made(env, napi_get_reference_value(env, ref, &value))
  return value!
}

private func function(_ env: OpaquePointer, _ name: String, _ callback: napi_callback, _ data: UnsafeMutableRawPointer?) throws(RexNodeError) -> OpaquePointer {
  var value: OpaquePointer?
  try made(env, napi_create_function(env, name, name.utf8.count, callback, data, &value))
  return value!
}

private func takeException(_ env: OpaquePointer) -> OpaquePointer {
  var value: OpaquePointer?
  napi_get_and_clear_last_exception(env, &value)
  return value ?? undefinedValue(env)
}

/// A JavaScript error with Expo's `code`: Error, TypeError or RangeError.
private func makeError(_ env: OpaquePointer, _ kind: RexNodeError.Kind?, code: String, message: String) -> OpaquePointer {
  var codeValue: OpaquePointer?
  var messageValue: OpaquePointer?
  var error: OpaquePointer?
  _ = code.withCString { napi_create_string_utf8(env, $0, code.utf8.count, &codeValue) }
  _ = message.withCString { napi_create_string_utf8(env, $0, message.utf8.count, &messageValue) }
  switch kind {
  case .type: napi_create_type_error(env, codeValue, messageValue, &error)
  case .range: napi_create_range_error(env, codeValue, messageValue, &error)
  default: napi_create_error(env, codeValue, messageValue, &error)
  }
  return error!
}

/// What a thrown Swift error becomes in JavaScript: a conversion error as itself, any other error as
/// the member's failure, worded as Expo words it.
private func javaScriptError(_ env: OpaquePointer, _ box: MemberBox, _ error: any Error) -> OpaquePointer? {
  if let conversion = error as? RexNodeError {
    if conversion.kind == .pending { return nil }
    return makeError(env, conversion.kind, code: conversion.code, message: conversion.description)
  }
  let failure = Failure(error)
  let prefix: String
  if case .getter = box.member.kind {
    prefix = "Getting the '\(box.label)' property has failed"
  } else {
    prefix = "Calling the '\(box.label)' function has failed"
  }
  return makeError(env, nil, code: failure.code, message: "\(prefix)\n→ Caused by: \(failure.message)")
}

// MARK: - Calls

private let maxInlineArguments = 16

/// The arguments of a call, in a stack buffer.
@inline(__always)
private func withArguments<R>(
  _ env: OpaquePointer, _ info: napi_callback_info?,
  _ body: (UnsafeBufferPointer<OpaquePointer?>, UnsafeMutableRawPointer?) -> R
) -> R {
  withUnsafeTemporaryAllocation(of: OpaquePointer?.self, capacity: maxInlineArguments) { slots in
    var count = maxInlineArguments
    var data: UnsafeMutableRawPointer?
    napi_get_cb_info(env, info, &count, slots.baseAddress, nil, &data)
    if count <= maxInlineArguments {
      return body(UnsafeBufferPointer(rebasing: slots[..<count]), data)
    }
    var all = [OpaquePointer?](repeating: nil, count: count)
    napi_get_cb_info(env, info, &count, &all, nil, nil)
    return all.withUnsafeBufferPointer { body($0, data) }
  }
}

private func arityError(_ member: RexNodeMember, _ count: Int) -> RexNodeError? {
  guard count < member.required || count > member.parameters else { return nil }
  let expected = member.required == member.parameters ? "\(member.required)" : "\(member.required)-\(member.parameters)"
  var error = RexNodeError(.type, code: "ERR_INVALID_ARGS_NUMBER", "Received \(count) arguments, but \(expected) was expected (\(member.name))")
  error.path = []
  return error
}

private let callMember: napi_callback = { env, info in
  guard let env else { return nil }
  return withArguments(env, info) { values, data -> OpaquePointer? in
    let box = Unmanaged<MemberBox>.fromOpaque(data!).takeUnretainedValue()
    switch box.member.kind {
    case .function(let body):
      if let error = arityError(box.member, values.count) {
        napi_throw_type_error(env, error.code, error.message)
        return nil
      }
      do {
        return try body(RexNodeArguments(env: env, values: values, member: box.member.name))
      } catch {
        if let value = javaScriptError(env, box, error) { napi_throw(env, value) }
        return nil
      }
    case .getter(let body):
      do {
        return try body(RexNodeArguments(env: env, values: values, member: box.member.name))
      } catch {
        if let value = javaScriptError(env, box, error) { napi_throw(env, value) }
        return nil
      }
    case .async(let body):
      do throws(RexNodeError) {
        return try callAsync(env, box, { .global(try body($0)) }, values)
      } catch {
        return nil
      }
    case .asyncOnMain(let body):
      do throws(RexNodeError) {
        return try callAsync(env, box, { .main(try body($0)) }, values)
      } catch {
        return nil
      }
    }
  }
}

/// Runs an async member's body to its result, as the call's completion reports it.
private func settle(_ operation: RexNodeOperation) async -> Result<RexNodeValue, FailureBox> {
  do {
    let value = try await operation()
    try Task.checkCancellation()
    return .success(value)
  } catch {
    return .failure(FailureBox(failure: Failure(error)))
  }
}

@MainActor
private func settleOnMain(_ operation: RexNodeMainOperation) async -> Result<RexNodeValue, FailureBox> {
  do {
    let value = try await operation()
    try Task.checkCancellation()
    return .success(value)
  } catch {
    return .failure(FailureBox(failure: Failure(error)))
  }
}

private func callAsync(
  _ env: OpaquePointer, _ box: MemberBox, _ body: (borrowing RexNodeArguments) throws -> RexNodeStart, _ values: UnsafeBufferPointer<OpaquePointer?>
) throws(RexNodeError) -> OpaquePointer {
  let host = host(env)
  let member = box.member
  var deferred: napi_deferred?
  var promise: OpaquePointer?
  try made(env, napi_create_promise(env, &deferred, &promise))
  func reject(_ value: OpaquePointer?) throws(RexNodeError) -> OpaquePointer {
    try made(env, napi_reject_deferred(env, deferred, value ?? takeException(env)))
    return promise!
  }
  // Argument errors reject the promise rather than throw, as a promise-returning function should.
  if values.count < member.required || values.count > member.parameters + 1, let error = arityError(member, values.count) {
    return try reject(makeError(env, .type, code: error.code, message: error.message))
  }
  // A trailing `{ signal }` after the declared parameters.
  var signal: OpaquePointer?
  if values.count == member.parameters + 1, let options = values[member.parameters] {
    let kind = typeOf(env, options)
    if kind == napi_object {
      let value = try get(env, options, "signal")
      let valueKind = typeOf(env, value)
      if valueKind != napi_undefined, valueKind != napi_null {
        signal = value
        var aborted = false
        napi_get_value_bool(env, try get(env, value, "aborted"), &aborted)
        if aborted { return try reject(try get(env, value, "reason")) }
      }
    } else if kind != napi_undefined {
      return try reject(makeError(env, .type, code: "ERR_ARGUMENT_CAST", message: "rex-node: the options of \(member.name) must be an object like { signal }"))
    }
  }
  let start: RexNodeStart
  do {
    let arguments = UnsafeBufferPointer(rebasing: values[..<min(values.count, member.parameters)])
    start = try body(RexNodeArguments(env: env, values: arguments, member: member.name))
  } catch {
    return try reject(javaScriptError(env, box, error))
  }
  host.nextCall += 1
  let call = host.nextCall
  let mailbox = host.mailbox
  let task: Task<Void, Never>
  switch start {
  case .global(let operation):
    task = Task {
      mailbox.post(.complete(call: call, await settle(operation)))
    }
  case .main(let operation):
    // Straight onto the main actor, with no job on the global executor first. Bun and Node call from the main
    // thread, so on macOS 26 and later the body starts right here (`Task.immediate`) and runs until it first
    // suspends; before that, the task is one job on the main queue, as NodeSwift's `Task { @MainActor in }`.
    if #available(macOS 26, iOS 26, *) {
      task = Task.immediate { @MainActor in
        mailbox.post(.complete(call: call, await settleOnMain(operation)))
      }
    } else {
      task = Task { @MainActor in
        mailbox.post(.complete(call: call, await settleOnMain(operation)))
      }
    }
  }
  host.pending[call] = Pending(deferred: deferred, task: task, member: box, abortCleanup: nil)
  host.retain(env)
  if let signal {
    let cancel = try function(env, "cancel", cancelCall, UnsafeMutableRawPointer(bitPattern: UInt(call)))
    var cleanup: OpaquePointer?
    var arguments: [OpaquePointer?] = [signal, cancel]
    try made(env, napi_call_function(env, undefinedValue(env), try dereference(env, host.onAbort!), 2, &arguments, &cleanup))
    host.pending[call]?.abortCleanup = try reference(env, cleanup!)
  }
  return promise!
}

/// The abort listener of one call: rejects at once with the signal's reason, then cancels the task,
/// whose completion only releases the call.
private let cancelCall: napi_callback = { env, info in
  guard let env else { return nil }
  withArguments(env, info) { values, data in
    let call = UInt64(UInt(bitPattern: data))
    let host = host(env)
    guard let pending = host.pending[call], let deferred = pending.deferred else { return }
    host.pending[call]?.deferred = nil
    pending.task.cancel()
    napi_reject_deferred(env, deferred, values.first.flatMap { $0 } ?? undefinedValue(env))
    host.release(env)
  }
  return nil
}

// MARK: - Draining

private let drain: napi_threadsafe_function_call_js = { env, _, context, _ in
  guard let env else { return }
  let host = Unmanaged<Host>.fromOpaque(context!).takeUnretainedValue()
  let messages = host.mailbox.state.withLock { state in
    state.scheduled = false
    let queue = state.queue
    state.queue = []
    return queue
  }
  for message in messages {
    var scope: napi_handle_scope?
    napi_open_handle_scope(env, &scope)
    switch message {
    case let .complete(call, result): try? complete(env, host, call, result)
    case let .event(subscription, payload): try? deliver(env, host, subscription, payload)
    }
    var pending = false
    napi_is_exception_pending(env, &pending)
    if pending { napi_fatal_exception(env, takeException(env)) }
    napi_close_handle_scope(env, scope)
  }
}

private func complete(_ env: OpaquePointer, _ host: Host, _ call: UInt64, _ result: Result<RexNodeValue, FailureBox>) throws(RexNodeError) {
  guard let pending = host.pending.removeValue(forKey: call) else { return }
  if let cleanup = pending.abortCleanup {
    var ignored: OpaquePointer?
    if let function = try? dereference(env, cleanup) {
      napi_call_function(env, undefinedValue(env), function, 0, nil, &ignored)
    }
    napi_delete_reference(env, cleanup)
  }
  guard let deferred = pending.deferred else { return }
  host.release(env)
  host.callsCompleted += 1
  switch result {
  case .success(let value):
    do throws(RexNodeError) {
      try made(env, napi_resolve_deferred(env, deferred, try value.make(env)))
    } catch {
      let rejection = error.kind == .pending ? takeException(env) : makeError(env, nil, code: error.code, message: error.message)
      try made(env, napi_reject_deferred(env, deferred, rejection))
    }
  case .failure(let box):
    try made(env, napi_reject_deferred(env, deferred, makeError(env, nil, code: box.failure.code, message: box.failure.message)))
  }
}

private func deliver(_ env: OpaquePointer, _ host: Host, _ id: UInt64, _ payload: Result<RexNodeValue, RexDecodeError>?) throws(RexNodeError) {
  guard let subscription = host.subscriptions[id] else { return }
  var arguments: [OpaquePointer?] = [try dereference(env, subscription.target), nil]
  let name = sinks.withLock { $0[id]?.event.name }
  guard let name else { return }
  arguments[1] = try string(env, name)
  switch payload {
  case .none: break
  case .success(let value)?: arguments.append(try value.make(env))
  case .failure(let error)?:
    napi_throw(env, makeError(env, nil, code: "ERR_REX_DECODE", message: "rex-node: event \(subscription.definition.name).\(name): \(error)"))
    throw .pending
  }
  host.eventsDelivered += 1
  var ignored: OpaquePointer?
  try made(env, napi_call_function(env, undefinedValue(env), try dereference(env, host.dispatch!), arguments.count, &arguments, &ignored))
}

/// Runs before the thread-safe function is finalized (cleanup hooks run in reverse order, and this one is
/// added after it): no Swift thread touches the function after this.
private let cleanup: @convention(c) (UnsafeMutableRawPointer?) -> Void = { argument in
  let host = Unmanaged<Host>.fromOpaque(argument!).takeUnretainedValue()
  host.closed = true
  host.mailbox.state.withLock { $0.closed = true }
  for (id, subscription) in host.subscriptions {
    _ = sinks.withLock { $0.removeValue(forKey: id) }
    subscription.definition.dispatcher.unsubscribe(token: subscription.token)
  }
  host.subscriptions = [:]
  for (_, pending) in host.pending { pending.task.cancel() }
  host.pending = [:]
}

// MARK: - Events

/// `subscribe(eventName, target)`: subscribes in Rex (which runs `didStartListening` on its count's 0 → 1)
/// and returns the subscription id, or -1 for a name the module doesn't declare.
private let subscribe: napi_callback = { env, info in
  guard let env else { return nil }
  return withArguments(env, info) { values, data -> OpaquePointer? in
    let definition = Unmanaged<RexNodeDefinition>.fromOpaque(data!).takeUnretainedValue()
    do throws(RexNodeError) {
      guard values.count >= 2 else { throw RexNodeError(.type, code: "ERR_INVALID_ARGS_NUMBER", "subscribe(eventName, target)") }
      let name = try String._rexNodeDecode(values[0]!, env)
      guard let event = definition.events.first(where: { $0.name == name }) else { return try (-1.0)._rexNodeEncode(env) }
      let host = host(env)
      if host.closed { throw RexNodeError(.type, code: "ERR_REX_CLOSED", "the environment is shutting down") }
      let id = nextSubscription.add(1, ordering: .relaxed).oldValue
      sinks.withLock { $0[id] = Sink(mailbox: host.mailbox, event: event) }
      host.subscriptions[id] = Subscription(definition: definition, token: 0, target: try reference(env, values[1]!))
      host.retain(env)
      let token = definition.dispatcher.subscribe(event: name, context: UnsafeMutableRawPointer(bitPattern: UInt(id)), callback: onEvent, drop: nil)
      host.subscriptions[id]?.token = token
      return try Double(id)._rexNodeEncode(env)
    } catch {
      if error.kind != .pending { napi_throw(env, makeError(env, error.kind, code: error.code, message: error.description)) }
      return nil
    }
  }
}

/// `unsubscribe(id)`: Rex runs `didStopListening` on its count's 1 → 0.
private let unsubscribe: napi_callback = { env, info in
  guard let env else { return nil }
  withArguments(env, info) { values, _ in
    var number = 0.0
    guard let first = values.first, napi_get_value_double(env, first, &number) == napi_ok else { return }
    let id = UInt64(number)
    let host = host(env)
    guard let subscription = host.subscriptions.removeValue(forKey: id) else { return }
    _ = sinks.withLock { $0.removeValue(forKey: id) }
    subscription.definition.dispatcher.unsubscribe(token: subscription.token)
    napi_delete_reference(env, subscription.target)
    host.release(env)
  }
  return nil
}

// MARK: - Exports

/// `init(dispatch, onAbort)`: the TypeScript runtime's event dispatcher and abort helper.
private let initialize: napi_callback = { env, info in
  guard let env else { return nil }
  withArguments(env, info) { values, _ in
    guard values.count >= 2 else {
      napi_throw_type_error(env, "ERR_INVALID_ARGS_NUMBER", "init(dispatch, onAbort)")
      return
    }
    let host = host(env)
    if let dispatch = host.dispatch { napi_delete_reference(env, dispatch) }
    if let onAbort = host.onAbort { napi_delete_reference(env, onAbort) }
    host.dispatch = try? reference(env, values[0]!)
    host.onAbort = try? reference(env, values[1]!)
  }
  return nil
}

/// This image, for finding the generated definitions in it and not in another Rex library.
nonisolated(unsafe) private let ownImage: UnsafeMutableRawPointer? = {
  var info = Dl_info()
  guard dladdr(#dsohandle, &info) != 0, let path = info.dli_fname else { return nil }
  return dlopen(path, RTLD_NOW | RTLD_NOLOAD)
}()

/// `module(className, signature?)`: the descriptor of a module of this library, `{ name, className,
/// object, events, subscribe }`; the same one on every call. With a signature (the manifest's, or
/// one a generated loader embeds), Rex's drift check runs against the module's own.
private let moduleExport: napi_callback = { env, info in
  guard let env else { return nil }
  return withArguments(env, info) { values, _ -> OpaquePointer? in
    do throws(RexNodeError) {
      guard values.count >= 1 else { throw RexNodeError(.type, code: "ERR_INVALID_ARGS_NUMBER", "module(className, signature?)") }
      let className = try String._rexNodeDecode(values[0]!, env)
      let expected = values.count > 1 ? try String?._rexNodeDecode(values[1]!, env) : nil
      let host = host(env)
      guard let symbol = dlsym(ownImage, "rex_node_\(className)_definition") else {
        throw RexNodeError(.type, code: "ERR_REX_NO_MODULE", "this library has no Rex module class \(className) with a Node half (rex_node_\(className)_definition)")
      }
      let make = unsafeBitCast(symbol, to: (@convention(c) () -> UnsafeRawPointer).self)
      let definition = Unmanaged<RexNodeDefinition>.fromOpaque(make()).takeUnretainedValue()
      if let expected, expected != definition.signature {
        throw RexNodeError(.type, code: "ERR_REX_DRIFT", "Rex module '\(definition.name)': \(signatureDifference(expected: expected, actual: definition.signature))")
      }
      if let cached = host.descriptors[className] { return try dereference(env, cached) }
      let descriptor = try newObject(env)
      try set(env, descriptor, "name", try string(env, definition.name))
      try set(env, descriptor, "className", try string(env, definition.className))
      try set(env, descriptor, "signature", try string(env, definition.signature))
      try set(env, descriptor, "object", try moduleObject(env, definition))
      try set(env, descriptor, "events", try definition.events.map(\.name)._rexNodeEncode(env))
      try set(env, descriptor, "subscribe", try function(env, "subscribe", subscribe, Unmanaged.passUnretained(definition).toOpaque()))
      host.descriptors[className] = try reference(env, descriptor)
      return descriptor
    } catch {
      if error.kind != .pending {
        let message = error.code == "ERR_REX_DRIFT" ? error.message : error.description
        napi_throw(env, makeError(env, nil, code: error.code, message: message))
      }
      return nil
    }
  }
}

/// Names the first member that differs, as Rex's Rust crate does.
func signatureDifference(expected: String, actual: String) -> String {
  let expectedParts = expected.split(separator: ";", omittingEmptySubsequences: false)
  let actualParts = actual.split(separator: ";", omittingEmptySubsequences: false)
  for index in 0..<max(expectedParts.count, actualParts.count) {
    let e = index < expectedParts.count ? expectedParts[index] : nil
    let a = index < actualParts.count ? actualParts[index] : nil
    switch (e, a) {
    case let (e?, a?) where e == a: continue
    case let (e?, a?): return "the Swift member '\(a)' differs from '\(e)', which the manifest describes; rebuild the manifest"
    case let (e?, nil): return "the Swift module has no member '\(e)'; rebuild the manifest"
    case let (nil, a?): return "the Swift module has a member '\(a)' that the manifest lacks; rebuild the manifest"
    case (nil, nil): break
    }
  }
  return "the signatures differ"
}

private func moduleObject(_ env: OpaquePointer, _ definition: RexNodeDefinition) throws(RexNodeError) -> OpaquePointer {
  let object = try newObject(env)
  // The names live as long as the definition, which lives as long as the process.
  let descriptors = definition.members.map { box in
    let isGetter: Bool
    if case .getter = box.member.kind { isGetter = true } else { isGetter = false }
    return napi_property_descriptor(
      utf8name: UnsafeRawPointer(box.member.name.utf8Start).assumingMemoryBound(to: CChar.self), name: nil,
      method: isGetter ? nil : callMember, getter: isGetter ? callMember : nil, setter: nil,
      value: nil, attributes: napi_enumerable, data: Unmanaged.passUnretained(box).toOpaque())
  }
  try made(env, napi_define_properties(env, object, descriptors.count, descriptors))
  return object
}

/// `stats()`: what this library's host holds, for tests and leak checks.
private let stats: napi_callback = { env, _ in
  guard let env else { return nil }
  let host = host(env)
  return try? { () throws(RexNodeError) -> OpaquePointer in
    let result = try newObject(env)
    try set(env, result, "pending", try Double(host.pending.count)._rexNodeEncode(env))
    try set(env, result, "subscriptions", try Double(host.subscriptions.count)._rexNodeEncode(env))
    try set(env, result, "alive", try Double(host.alive)._rexNodeEncode(env))
    try set(env, result, "callsCompleted", try Double(host.callsCompleted)._rexNodeEncode(env))
    try set(env, result, "eventsDelivered", try Double(host.eventsDelivered)._rexNodeEncode(env))
    try set(env, result, "sinks", try Double(sinks.withLock { $0.count })._rexNodeEncode(env))
    return result
  }()
}

private let noop: napi_callback = { _, _ in nil }

private func register(_ env: OpaquePointer, _ exports: OpaquePointer) throws(RexNodeError) -> OpaquePointer {
  // Never freed: the cleanup hook may run after the instance data's finalizer.
  let host = Unmanaged.passRetained(Host())
  var function: napi_threadsafe_function?
  // A no-op function: Bun requires one even when `call_js` does all the work.
  try made(env, napi_create_threadsafe_function(
    env, try RexNodeAPI.function(env, "drain", noop, nil), nil, try string(env, "rex-node"), 0, 1, nil, nil,
    host.toOpaque(), drain, &function))
  try made(env, napi_unref_threadsafe_function(env, function))
  host.takeUnretainedValue().mailbox.function = function
  try made(env, napi_set_instance_data(env, host.toOpaque(), nil, nil))
  try made(env, napi_add_env_cleanup_hook(env, cleanup, host.toOpaque()))

  try set(env, exports, "module", try RexNodeAPI.function(env, "module", moduleExport, nil))
  try set(env, exports, "init", try RexNodeAPI.function(env, "init", initialize, nil))
  try set(env, exports, "unsubscribe", try RexNodeAPI.function(env, "unsubscribe", unsubscribe, nil))
  try set(env, exports, "stats", try RexNodeAPI.function(env, "stats", stats, nil))
  var version: UInt32 = 0
  try made(env, napi_get_version(env, &version))
  try set(env, exports, "napiVersion", try Double(version)._rexNodeEncode(env))
  try set(env, exports, "implementation", try string(env, "node-half"))
  return exports
}

@_cdecl("napi_register_module_v1")
public func napi_register_module_v1(_ env: OpaquePointer?, _ exports: OpaquePointer?) -> OpaquePointer? {
  guard let env, let exports else { return nil }
  return try? register(env, exports)
}
