#ifndef REX_SPIKE_H
#define REX_SPIKE_H

#include <stdint.h>

/// The functions of the Rust static library (examples/expo-app/rust). Each string result is
/// allocated by Rust and released with `rex_spike_free`.
char *rex_spike_early(void);
char *rex_spike_call(const char *module, const char *member);
void rex_spike_subscribe(const char *module, const char *event);
void rex_spike_unsubscribe(const char *module, const char *event);
int64_t rex_spike_received(const char *module, const char *event);
double rex_spike_bench(const char *module, const char *member, int64_t iterations);
void rex_spike_free(char *string);

#endif
