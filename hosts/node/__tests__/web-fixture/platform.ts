import { Reader, Writer, rexWebCallClosureSync, rexWebReleaseClosure } from "../../src/web/index.ts";

let caption = "";

export const WebFixturePlatform: Record<string, Record<string, (args: Uint8Array) => Uint8Array | Promise<Uint8Array>>> = {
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
    runCallback(args) {
      const r = new Reader(args);
      const id = r.readI32();
      try {
        const out = rexWebCallClosureSync(id, encodeScalars(2));
        const w = new Writer();
        w.writeI32(new Reader(out).readI32());
        return w.toUint8Array();
      } finally {
        rexWebReleaseClosure(id);
      }
    },
    touchBuffer(args) {
      const r = new Reader(args);
      const data = r.readBytes();
      const copy = data.slice();
      if (copy.length > 0) copy[0] = 9;
      const w = new Writer();
      w.writeI32(copy.length > 0 ? copy[0] : 0);
      w.writeBytes(copy);
      return w.toUint8Array();
    },
    caption(args) {
      const r = new Reader(args);
      if (args.byteLength === 0) {
        const w = new Writer();
        w.writeString(caption);
        return w.toUint8Array();
      }
      caption = r.readString();
      return new Uint8Array(0);
    },
    echoDelayed(args) {
      const snapshot = args.slice();
      return new Promise((resolve) => {
        setTimeout(() => {
          const r = new Reader(snapshot);
          const text = r.readString();
          const w = new Writer();
          w.writeString(text);
          resolve(w.toUint8Array());
        }, 8);
      });
    },
    delayed(args) {
      const r = new Reader(args);
      const ms = r.readI32();
      if (ms === -1) {
        return Promise.reject(
          Object.assign(new Error("delayed rejected"), { code: "ERR_REX_WEB_ASYNC" }),
        );
      }
      return new Promise((resolve) => {
        const delay = Math.min(Math.max(ms, 0), 30);
        setTimeout(() => {
          const w = new Writer();
          w.writeI32(ms);
          resolve(w.toUint8Array());
        }, delay);
      });
    },
  },
};

function encodeScalars(value: number) {
  const w = new Writer();
  w.writeI32(value);
  return w.toUint8Array();
}