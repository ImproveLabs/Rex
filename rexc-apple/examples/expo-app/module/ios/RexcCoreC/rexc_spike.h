#ifndef REXC_SPIKE_H
#define REXC_SPIKE_H

#include <stdint.h>

/// The functions of the Rust static library (examples/expo-app/rust). Each string result is
/// allocated by Rust and released with `rexc_spike_free`.
char *rexc_spike_early(void);
char *rexc_spike_call(const char *module, const char *member);
void rexc_spike_subscribe(const char *module, const char *event);
void rexc_spike_unsubscribe(const char *module, const char *event);
int64_t rexc_spike_received(const char *module, const char *event);
double rexc_spike_bench(const char *module, const char *member, int64_t iterations);
void rexc_spike_free(char *string);

#endif
