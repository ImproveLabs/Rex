#pragma once
#include <stdint.h>

/// Runs Rust's calls into the Rexc modules; 0 when every check passed. Defined in `rust/src/app_calls.rs`.
int32_t mac_app_rust_run(void);

/// A plain Rust function that Swift calls.
int64_t mac_app_rust_multiply(int64_t a, int64_t b);
