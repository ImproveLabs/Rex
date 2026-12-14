export { rexWebReady, type RexWebReadyOptions } from "./ready.ts";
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
export { Reader, Writer } from "./codec.ts";
export {
  rexWebEncodeClosure,
  rexWebRetainClosure,
  rexWebReleaseClosure,
  rexWebCallClosure,
  rexWebCallClosureSync,
  rexWebClosureTableSize,
} from "./closures.ts";