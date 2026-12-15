export { rexWebEncode } from "./arguments.ts";
export { rexWebReady, rexWebRustSyncClosureTableSize, type RexWebReadyOptions } from "./ready.ts";
export {
  assertReady,
  rexWebInvoke,
  rexWebInvokeAsync,
  rexWebDisposeObject,
  rexWebAddModuleListener,
  RexWebHost,
  type PlatformHalf,
  type PlatformMember,
} from "./host.ts";
export {
  rexWebRetainClosure,
  rexWebReleaseClosure,
  rexWebCallClosure,
  rexWebClosureTableSize,
} from "./closures.ts";