import { Reader, Writer, rexWebInvoke } from "../../src/web/index.ts";
import type { WebFixtureModule } from "../../../../crates/rex-web-fixture/generated/typescript/WebFixture.gen.ts";

/** Web runtime mirror of `generated/typescript/WebFixture.gen.web.ts` for tests (relative imports). */
export const WebFixture: WebFixtureModule & { name: string } = {
  name: "WebFixture",
  add(a: number, b: number) {
    const w = new Writer();
    w.writeI32(a);
    w.writeI32(b);
    const bytes = rexWebInvoke("WebFixture", "add", w.toUint8Array());
    const r = new Reader(bytes);
    return r.readI32();
  },
  echo(text: string) {
    const w = new Writer();
    w.writeString(text);
    const bytes = rexWebInvoke("WebFixture", "echo", w.toUint8Array());
    const r = new Reader(bytes);
    return r.readString();
  },
  reversed(data: Uint8Array) {
    const w = new Writer();
    w.writeBytes(data);
    const bytes = rexWebInvoke("WebFixture", "reversed", w.toUint8Array());
    const r = new Reader(bytes);
    return r.readBytes();
  },
  maybe(value: number | null) {
    const w = new Writer();
    w.writeOptional(value, (v) => {
      w.writeI32(v);
    });
    const bytes = rexWebInvoke("WebFixture", "maybe", w.toUint8Array());
    const r = new Reader(bytes);
    return r.readOptional(() => r.readI32());
  },
  sorted(values: number[]) {
    const w = new Writer();
    w.writeList(values, (v) => {
      w.writeI32(v);
    });
    const bytes = rexWebInvoke("WebFixture", "sorted", w.toUint8Array());
    const r = new Reader(bytes);
    return r.readList(() => r.readI32());
  },
  flip(value: boolean) {
    const w = new Writer();
    w.writeBool(value);
    const bytes = rexWebInvoke("WebFixture", "flip", w.toUint8Array());
    const r = new Reader(bytes);
    return r.readBool();
  },
  get label() {
    const bytes = rexWebInvoke("WebFixture", "label", new Uint8Array(0));
    const r = new Reader(bytes);
    return r.readString();
  },
};