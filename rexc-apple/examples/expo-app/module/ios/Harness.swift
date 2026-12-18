import ExpoModulesCore
import Foundation
import RexcCoreC

/// Called by the app delegate before React Native starts: Rust binds the modules and calls them, so
/// Rexc creates their one instance before any JavaScript runtime or app context exists.
public enum RexcSpikeBoot {
  nonisolated(unsafe) static var earlyReport = "not run"

  public static func start() {
    earlyReport = takeString(rexc_spike_early())
    log("REXC early: \(earlyReport)")
  }

  static func log(_ line: String) {
    print(line)
    fflush(stdout)
  }

  static func takeString(_ pointer: UnsafeMutablePointer<CChar>?) -> String {
    guard let pointer else { return "" }
    defer { rexc_spike_free(pointer) }
    return String(cString: pointer)
  }
}

/// What the JavaScript driver (App.js) uses to drive the Rust side and to report.
@ExpoModule
public final class RexcSpikeHarness {
  nonisolated(unsafe) static var passes = 0

  @JS func log(_ line: String) {
    RexcSpikeBoot.log(line)
  }

  @JS func early() -> String {
    RexcSpikeBoot.earlyReport
  }

  /// The number of the JavaScript run: 1 at launch, 2 after the reload.
  @JS func pass() -> Int {
    RexcSpikeHarness.passes += 1
    return RexcSpikeHarness.passes
  }

  @JS func appContextId() -> String {
    guard let appContext else { return "none" }
    return String(UInt(bitPattern: ObjectIdentifier(appContext).hashValue), radix: 16)
  }

  @JS func rust(_ module: String, _ member: String) -> String {
    RexcSpikeBoot.takeString(rexc_spike_call(module, member))
  }

  @JS func rustSubscribe(_ module: String, _ event: String) {
    rexc_spike_subscribe(module, event)
  }

  @JS func rustUnsubscribe(_ module: String, _ event: String) {
    rexc_spike_unsubscribe(module, event)
  }

  @JS func rustReceived(_ module: String, _ event: String) -> Int {
    Int(rexc_spike_received(module, event))
  }

  @JS func rustBench(_ module: String, _ member: String, _ iterations: Int) -> Double {
    rexc_spike_bench(module, member, Int64(iterations))
  }

  nonisolated(unsafe) static var memory: [String: String] = [:]

  /// Keeps a value across the reload, for the second run to compare with.
  @JS func remember(_ key: String, _ value: String) {
    RexcSpikeHarness.memory[key] = value
  }

  @JS func recall(_ key: String) -> String {
    RexcSpikeHarness.memory[key] ?? ""
  }

  @JS func reload() {
    appContext?.reloadAppAsync("Rexc spike: second pass")
  }

  @JS func finish(_ code: Int) {
    RexcSpikeBoot.log("REXC finish \(code)")
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { exit(Int32(code)) }
  }
}
