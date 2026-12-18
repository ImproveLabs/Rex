import Foundation
import NodeAPI

// The same bodies as ../rexc/Sources/BenchRexc/Bench.swift.

struct BenchState: Encodable, Sendable {
  var bundleId: String?
  var frontmostBundleId: String?
  var role: String?
  var placeholder: String?
  var description: String?
  var focused: Bool = false
  var value: String?
  var windowOpen: Bool?
}

let sampleState = BenchState(
  bundleId: "com.example.launcher", frontmostBundleId: "com.example.launcher", role: "AXTextField",
  placeholder: "Search for apps and commands...", description: nil, focused: true, value: "hello", windowOpen: true)

/// A `mainActorPromise` helper as NodeSwift add-ons commonly write it: the body runs on the main
/// actor, the promise settles through a NodeAsyncQueue captured on the JavaScript thread.
@NodeActor
func mainActorPromise<T: NodeValueConvertible & Sendable>(
  _ operation: @escaping @MainActor @Sendable () async throws -> T
) throws -> NodePromise {
  let deferred = try NodePromise.Deferred()
  let queue = try NodeAsyncQueue(label: "bench.main-actor-action").handle()
  Task { @MainActor in
    let result: Result<T, Error>
    do {
      result = .success(try await operation())
    } catch {
      result = .failure(error)
    }
    do {
      try queue.queue.run { [queue] in
        _ = queue
        try deferred(result.map { $0 as NodeValueConvertible })
      }
    } catch {
      NSLog("completion queue unavailable: %@", String(describing: error))
    }
  }
  return deferred.promise
}

/// The same, with the body on Swift's global executor (what a Rexc async member does).
@NodeActor
func globalPromise<T: NodeValueConvertible & Sendable>(
  _ operation: @escaping @Sendable () async throws -> T
) throws -> NodePromise {
  let deferred = try NodePromise.Deferred()
  let queue = try NodeAsyncQueue(label: "bench.global-action").handle()
  Task.detached {
    let result: Result<T, Error>
    do {
      result = .success(try await operation())
    } catch {
      result = .failure(error)
    }
    do {
      try queue.queue.run { [queue] in
        _ = queue
        try deferred(result.map { $0 as NodeValueConvertible })
      }
    } catch {
      NSLog("completion queue unavailable: %@", String(describing: error))
    }
  }
  return deferred.promise
}

func json<T: Encodable>(_ value: T) throws -> String {
  String(decoding: try JSONEncoder().encode(value), as: UTF8.self)
}

#NodeModule(exports: [
  "add": try NodeFunction { (a: Int, b: Int) -> Int in a + b },
  "echo": try NodeFunction { (text: String) -> String in text },
  "asyncNoop": try NodeFunction { () throws -> NodePromise in try globalPromise { true } },
  "asyncEcho": try NodeFunction { (text: String) throws -> NodePromise in try globalPromise { text } },
  "onMain": try NodeFunction { () throws -> NodePromise in try mainActorPromise { true } },
  "stateJSON": try NodeFunction { () throws -> String in try json(sampleState) },
  // `count` events from another thread, each a call into JavaScript through a NodeAsyncQueue (NodeSwift's
  // thread-safe function); resolves after the last.
  "emitTicks": try NodeFunction { (count: Int, listener: NodeFunction) throws -> NodePromise in
    let deferred = try NodePromise.Deferred()
    let queue = try NodeAsyncQueue(label: "bench.emit").handle()
    Thread.detachNewThread {
      for index in 0..<count {
        try? queue.queue.run { [queue] in
          _ = queue
          _ = try listener(try NodeObject(["index": index, "label": "tick"]))
          if index == count - 1 { try deferred(.success(count)) }
        }
      }
    }
    return deferred.promise
  },
])
