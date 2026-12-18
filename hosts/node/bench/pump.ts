// Services the main dispatch queue (where Swift's MainActor runs) from Bun's JavaScript thread, which
// is the process's main thread: plain `bun` never runs the main CFRunLoop, so `await MainActor.run`
// would wait forever. A host that runs Bun on a worker thread and the run loop on the main thread needs no
// pump. The same pump serves the NodeSwift and the Rexc add-on.
import { dlopen, FFIType } from "bun:ffi";

const cf = dlopen("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation", {
  CFStringCreateWithCString: { args: [FFIType.ptr, FFIType.cstring, FFIType.u32], returns: FFIType.ptr },
  CFRunLoopRunInMode: { args: [FFIType.ptr, FFIType.f64, FFIType.bool], returns: FFIType.i32 },
});
const kCFStringEncodingUTF8 = 0x08000100;
const mode = cf.symbols.CFStringCreateWithCString(null, Buffer.from("kCFRunLoopDefaultMode\0"), kCFStringEncodingUTF8);

/** Runs the main run loop once, without waiting: whatever the main queue holds runs now. */
export function pumpOnce(): void {
  cf.symbols.CFRunLoopRunInMode(mode, 0, true);
}

let timer: ReturnType<typeof setInterval> | undefined;

/** Pumps every millisecond until `stopPump`; the timer doesn't keep the process alive. */
export function startPump(): void {
  timer ??= setInterval(pumpOnce, 1);
  timer.unref?.();
}

export function stopPump(): void {
  if (timer) clearInterval(timer);
  timer = undefined;
}
