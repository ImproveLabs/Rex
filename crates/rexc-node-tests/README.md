# Rust modules on Bun and Node

The Hermes harness's fixture (`../rexc-js-tests/src`, compiled unchanged) built as a Node add-on through `rexc`'s `node`
feature, the rexc_js.h table over Node-API. `test.ts` builds it, bundles `test.js` and `drift.js` as `build.sh` does,
and runs each script under Bun and Node with the globals `Runner.cpp` installs (`runner.mjs`): `test.js`, `drift.js`,
`gate.js` and `lifetimes.js` from `../rexc-js-tests`, unchanged.

`lifecycle.mjs` adds what a Node host has and Hermes does not, one process per case:

- `exit`: with nothing pending and no listener held, the process exits by itself;
- `listener`: a listener Rust holds keeps the process alive until Rust releases it (50,000 events from a thread);
- `signal`: a pending call keeps it alive; `AbortSignal.timeout`, `AbortController` and an already aborted signal
  reject at once and drop the Rust future;
- `uncaught`: without a reporter, a listener's exception reaches `uncaughtException`;
- `teardown`: terminating a worker cancels its futures and releases its objects and subscriptions.

```sh
bun test.ts
```

`reentrancy.js` stays Hermes-only: it replaces `globalThis.Promise`, which Node-API's promises never call.
