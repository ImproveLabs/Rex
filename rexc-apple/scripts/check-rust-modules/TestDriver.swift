import ExpoModulesCore
import Foundation
import HermesHarness
import RexcCore

private func fail(_ message: String) -> Never {
  fputs("FAIL: \(message)\n", stderr)
  exit(1)
}

private final class HostBridgeContext: @unchecked Sendable {
  let provider: _RexcRustModulesProviding.Type
  var rustRuntime: _RexcRustModulesRuntime?
  let swiftModules = ["SwiftOnly", "Colliding"]

  init(provider: _RexcRustModulesProviding.Type) {
    self.provider = provider
  }
}

private func dupCString(_ string: String) -> UnsafeMutablePointer<CChar> {
  let utf8 = Array(string.utf8CString)
  let ptr = UnsafeMutablePointer<CChar>.allocate(capacity: utf8.count)
  ptr.initialize(from: utf8, count: utf8.count)
  return ptr
}

private func makeSwiftOnlyModule(runtimePointer: UnsafeMutableRawPointer, outObjectPointer: UnsafeMutableRawPointer) {
  // Use HermesHarness/jsi via an inline tiny C helper? Instead, pass a sentinel or check in C++!
  // We populate SwiftOnly inside HermesHarness if returned as a special no-error miss or via a small runtime eval.
  _ = (runtimePointer, outObjectPointer)
}

private final class SessionBox: NSObject, @unchecked Sendable {
  let session: OpaquePointer
  init(session: OpaquePointer) {
    self.session = session
  }
}

private func runSession(pass: Int, provider: _RexcRustModulesProviding.Type, testHbc: String, driftHbc: String?) {
  let context = HostBridgeContext(provider: provider)
  let contextPtr = Unmanaged.passRetained(context).toOpaque()
  defer { Unmanaged<HostBridgeContext>.fromOpaque(contextPtr).release() }

  let getModule: RexcTestGetModuleFn = { rawCtx, runtimePointer, rawName, outObjectPointer, outError in
    guard let rawCtx else { return false }
    let ctx = Unmanaged<HostBridgeContext>.fromOpaque(rawCtx).takeUnretainedValue()
    let name = String(cString: rawName)
    let hasSwift = ctx.swiftModules.contains(name)
    let hasRust = ctx.provider.hasModule(named: name)
    if hasSwift && hasRust {
      outError?.pointee = dupCString("A Rust module and a Swift module cannot share the same name '\(name)'")
      return false
    }
    if hasSwift {
      // Marked via sentinel error string handled on C++ side so we don't duplicate JSI code here, OR handle below.
      outError?.pointee = dupCString("__SWIFT_ONLY_MODULE__")
      return false
    }
    guard hasRust, let rustRuntime = ctx.rustRuntime else {
      return false
    }
    var err: NSString?
    let found = rustRuntime.materializeModule(
      named: name,
      intoObjectPointer: outObjectPointer,
      errorMessage: &err
    )
    if let err {
      outError?.pointee = dupCString(err as String)
      return false
    }
    return found
  }

  let getNames: RexcTestGetNamesFn = { rawCtx, outNames in
    guard let rawCtx else { return 0 }
    let ctx = Unmanaged<HostBridgeContext>.fromOpaque(rawCtx).takeUnretainedValue()
    var names = ctx.swiftModules
    var seen = Set(names)
    for name in ctx.provider.getModuleNames() where seen.insert(name).inserted {
      names.append(name)
    }
    let array = UnsafeMutablePointer<UnsafePointer<CChar>>.allocate(capacity: names.count)
    for (index, name) in names.enumerated() {
      array[index] = UnsafePointer(dupCString(name))
    }
    outNames.pointee = array
    return names.count
  }

  let freeNames: RexcTestFreeNamesFn = { rawNames, count in
    guard let rawNames else { return }
    for index in 0..<count {
      UnsafeMutablePointer(mutating: rawNames[index]).deallocate()
    }
    UnsafeMutablePointer(mutating: rawNames).deallocate()
  }

  let session = rexc_hermes_start(contextPtr, getModule, getNames, freeNames)
  let sessionBox = SessionBox(session: session)

  // Attach _RexcRustModulesBridge on the JS thread before the first lookup.
  var attachTuple = (context, sessionBox)
  withUnsafeMutablePointer(to: &attachTuple) { tuplePtr in
    rexc_hermes_run_sync(session, { rawTuple, runtimePointer in
      guard let rawTuple else { return }
      let (ctx, box) = rawTuple.assumingMemoryBound(to: (HostBridgeContext, SessionBox).self).pointee
      let scheduleFn: @convention(c) (
        UnsafeMutableRawPointer,
        @convention(c) (UnsafeMutableRawPointer?) -> Void,
        UnsafeMutableRawPointer?,
        @convention(c) (UnsafeMutableRawPointer?) -> Void
      ) -> Void = { schedulerPtr, runFn, taskCtx, destroyFn in
        let box = Unmanaged<SessionBox>.fromOpaque(schedulerPtr).takeUnretainedValue()
        rexc_hermes_post_on_js_thread(UnsafeMutableRawPointer(box.session), runFn, taskCtx, destroyFn)
      }
      let reportFn: @convention(c) (UnsafeMutableRawPointer, UnsafeRawPointer) -> Void = { rtPtr, errPtr in
        rexc_hermes_report_js_error(rtPtr, errPtr)
      }
      var missingErr: NSString?
      let missing = ctx.provider.createRuntime(
        forPointer: runtimePointer,
        scheduler: nil,
        scheduleFn: nil,
        reportErrorFn: nil,
        errorMessage: &missingErr
      )
      guard missing == nil, let missingMessage = missingErr as String?, !missingMessage.isEmpty else {
        fail("expected missing scheduler to fail at createRuntime")
      }

      var attachErr: NSString?
      ctx.rustRuntime = ctx.provider.createRuntime(
        forPointer: runtimePointer,
        scheduler: box,
        scheduleFn: unsafeBitCast(scheduleFn, to: UnsafeRawPointer.self),
        reportErrorFn: unsafeBitCast(reportFn, to: UnsafeRawPointer.self),
        errorMessage: &attachErr
      )
      if let attachErr {
        fail("createRuntime failed: \(attachErr)")
      }
    }, tuplePtr)
  }

  guard context.rustRuntime != nil else {
    fail("Pass \(pass): createRuntime returned nil")
  }

  var evalErr: UnsafeMutablePointer<CChar>?
  if !rexc_hermes_eval_hbc(session, testHbc, &evalErr) {
    let message = evalErr.map { String(cString: $0) } ?? "unknown error"
    rexc_hermes_free_string(evalErr)
    fail("Pass \(pass): test.hbc failed: \(message)")
  }
  if let driftHbc {
    if !rexc_hermes_eval_hbc(session, driftHbc, &evalErr) {
      let message = evalErr.map { String(cString: $0) } ?? "unknown error"
      rexc_hermes_free_string(evalErr)
      fail("Pass \(pass): drift.hbc failed: \(message)")
    }
  }

  if !rexc_hermes_wait_flag(session, "__asyncDone", 5000) {
    fail("Pass \(pass): async Host::post task did not complete on JS thread")
  }

  let posts = rexc_hermes_post_count(session)
  if posts == 0 {
    fail("Pass \(pass): expected Host::post to run > 0 times")
  }

  let reportedCount = rexc_hermes_reported_error_count(session)
  let lastReported = rexc_hermes_last_reported_error(session).map { String(cString: $0) } ?? ""
  if reportedCount != 1 || !lastReported.contains("listener boom 99") {
    fail("Pass \(pass): expected 1 reported error with 'listener boom 99', got \(reportedCount): \(lastReported)")
  }

  // Close Rust runtime on the JS thread before tearing down Hermes.
  rexc_hermes_stop(session, { rawCtx in
    guard let rawCtx else { return }
    let ctx = Unmanaged<HostBridgeContext>.fromOpaque(rawCtx).takeUnretainedValue()
    ctx.rustRuntime?.close()
    ctx.rustRuntime = nil
  }, contextPtr)

  print("Pass \(pass): macOS real Hermes tests passed (posts=\(posts), reported=\(reportedCount))")
}

@main
enum Main {
  static func main() {
    let args = CommandLine.arguments
    guard args.count >= 3 else {
      fail("Usage: check-rust-modules <test.hbc> <drift.hbc>")
    }
    let testHbc = args[1]
    let driftHbc = args[2]

    guard rexc_test_register() else {
      fail("rexc_test_register failed")
    }
    guard let provider = NSClassFromString("_RexcRustModulesBridge") as? _RexcRustModulesProviding.Type else {
      fail("NSClassFromString(\"_RexcRustModulesBridge\") returned nil")
    }

    // Pass 1 + Pass 2 (reload across two separate Hermes runtimes)
    runSession(pass: 1, provider: provider, testHbc: testHbc, driftHbc: driftHbc)
    runSession(pass: 2, provider: provider, testHbc: testHbc, driftHbc: driftHbc)
    print("All macOS Hermes Rust module tests passed across reload!")
  }
}
