import { Reader, Writer, rexWebInvoke } from "../../src/web/index.ts";
import type { WebRustModule } from "../../../../crates/rex-web-fixture/generated/typescript/WebRust.gen.ts";

/** Web runtime mirror of `generated/typescript/WebRust.gen.web.ts` for tests (relative imports). */
export const WebRust: WebRustModule = {
  combine(a: number, b: number) {
    const w = new Writer();
    w.writeI32(a);
    w.writeI32(b);
    const bytes = rexWebInvoke("WebRust", "combine", w.toUint8Array());
    const r = new Reader(bytes);
    return r.readI32();
  },
  greet(name: string) {
    const w = new Writer();
    w.writeString(name);
    const bytes = rexWebInvoke("WebRust", "greet", w.toUint8Array());
    const r = new Reader(bytes);
    return r.readString();
  },
};