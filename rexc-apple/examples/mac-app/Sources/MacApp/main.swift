import Foundation
import MacAppModules
import MacAppRust
import RexcCore

// Swift owns `main`. Rust runs its checks against the Rexc modules of this executable and of
// `MacAppModules`, then Swift checks that it shares Rust's instance and calls a Rust function.
// Line-buffer stdout so Swift's and Rust's lines keep their order.
setvbuf(stdout, nil, _IOLBF, 0)
#if swift(>=6)
print("swift: main (Swift 6 mode)")
#else
print("swift: main (Swift 5 mode)")
#endif
let status = mac_app_rust_run()
guard status == 0 else {
  print("swift: rust failed (\(status))")
  exit(1)
}
let counter = RexcRegistry.shared.instance(of: Counter.self)
print("swift: Counter.current() after Rust = \(counter.current())")
print("swift: Counter instances created = \(RexcRegistry.shared.creationCount(of: Counter.self))")
print("swift: rust multiply(6, 7) = \(mac_app_rust_multiply(6, 7))")
print("swift: done")
