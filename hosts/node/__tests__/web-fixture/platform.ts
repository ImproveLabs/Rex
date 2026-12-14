import { Reader, Writer } from "../../src/web/index.ts";
export const WebFixturePlatform: Record<string, Record<string, (args: Uint8Array) => Uint8Array>> = {
  WebFixture: {
    add(args) {
      const r = new Reader(args);
      const a = r.readI32();
      const b = r.readI32();
      const w = new Writer();
      w.writeI32(a + b);
      return w.toUint8Array();
    },
    echo(args) {
      const r = new Reader(args);
      const text = r.readString();
      const w = new Writer();
      w.writeString(text);
      return w.toUint8Array();
    },
    reversed(args) {
      const r = new Reader(args);
      const data = r.readBytes();
      const w = new Writer();
      w.writeBytes(data.slice().reverse());
      return w.toUint8Array();
    },
    maybe(args) {
      const r = new Reader(args);
      const value = r.readOptional(() => r.readI32());
      const w = new Writer();
      w.writeOptional(value, (v) => w.writeI32(v));
      return w.toUint8Array();
    },
    sorted(args) {
      const r = new Reader(args);
      const values = r.readList(() => r.readI32());
      values.sort((a, b) => a - b);
      const w = new Writer();
      w.writeList(values, (v) => w.writeI32(v));
      return w.toUint8Array();
    },
    flip(args) {
      const r = new Reader(args);
      const value = r.readBool();
      const w = new Writer();
      w.writeBool(!value);
      return w.toUint8Array();
    },
    label() {
      const w = new Writer();
      w.writeString("web-fixture");
      return w.toUint8Array();
    },
  },
};