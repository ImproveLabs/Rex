// src/web/codec.ts
class Writer {
  #bytes = [];
  writeI32(value) {
    const v = value | 0;
    this.#bytes.push(v & 255, v >> 8 & 255, v >> 16 & 255, v >> 24 & 255);
  }
  writeBool(value) {
    this.#bytes.push(value ? 1 : 0);
  }
  writeF64(value) {
    const buf = new ArrayBuffer(8);
    new DataView(buf).setFloat64(0, value, true);
    this.#bytes.push(...new Uint8Array(buf));
  }
  writeString(value) {
    if ([...value].every((c) => c.charCodeAt(0) < 128)) {
      this.writeI32(value.length);
      for (const ch of value)
        this.#bytes.push(ch.charCodeAt(0));
      return;
    }
    const units = [...value].map((c) => c.charCodeAt(0));
    this.writeI32(-units.length);
    for (const unit of units) {
      this.#bytes.push(unit & 255, unit >> 8 & 255);
    }
  }
  writeOptional(value, write) {
    if (value === null || value === undefined) {
      this.#bytes.push(0);
      return;
    }
    this.#bytes.push(1);
    write(value);
  }
  writeBytes(value) {
    this.writeI32(value.length);
    for (const byte of value)
      this.#bytes.push(byte);
  }
  writeDate(value) {
    this.writeF64(value.getTime());
  }
  writeList(values, write) {
    this.writeI32(values.length);
    for (const value of values)
      write(value);
  }
  writeStringMap(values, write) {
    const keys = Object.keys(values).sort();
    this.writeI32(keys.length);
    for (const key of keys) {
      this.writeString(key);
      write(values[key]);
    }
  }
  writeRecord(_value, _write) {
    throw new Error("structured records are not encoded on web yet");
  }
  toUint8Array() {
    return new Uint8Array(this.#bytes);
  }
}

class Reader {
  #view;
  #pos = 0;
  constructor(bytes) {
    this.#view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  }
  readI32() {
    const v = this.#view.getInt32(this.#pos, true);
    this.#pos += 4;
    return v;
  }
  readBool() {
    return this.#bytes.readU8() !== 0;
  }
  get #bytes() {
    return { readU8: () => this.#view.getUint8(this.#pos++) };
  }
  readF64() {
    const v = this.#view.getFloat64(this.#pos, true);
    this.#pos += 8;
    return v;
  }
  readString() {
    const len = this.readI32();
    if (len >= 0) {
      let out = "";
      for (let i = 0;i < len; i++)
        out += String.fromCharCode(this.#view.getUint8(this.#pos++));
      return out;
    }
    const count = -len;
    const units = [];
    for (let i = 0;i < count; i++) {
      units.push(this.#view.getUint16(this.#pos, true));
      this.#pos += 2;
    }
    return String.fromCharCode(...units);
  }
  readOptional(read) {
    if (this.#view.getUint8(this.#pos++) === 0)
      return null;
    return read();
  }
  readBytes() {
    const len = this.readI32();
    const start = this.#pos;
    this.#pos += len;
    return new Uint8Array(this.#view.buffer, this.#view.byteOffset + start, len);
  }
  readDate() {
    return new Date(this.readF64());
  }
  readList(read) {
    const len = this.readI32();
    const out = [];
    for (let i = 0;i < len; i++)
      out.push(read());
    return out;
  }
  readStringMap(read) {
    const len = this.readI32();
    const out = {};
    for (let i = 0;i < len; i++) {
      const key = this.readString();
      out[key] = read();
    }
    return out;
  }
  readRecord(read) {
    return read();
  }
}

// src/web/host.ts
var ready = false;
var wasmInvoke = null;
var platform = {};
function configureWebHost(options) {
  wasmInvoke = options.invoke;
  platform = options.platform ?? {};
  ready = true;
}
function assertReady() {
  if (!ready || !wasmInvoke) {
    throw Object.assign(new Error("call rexWebReady() before using Rex modules on web"), {
      code: "ERR_REX_WEB_NOT_READY"
    });
  }
}
function rexWebPlatformInvoke(module, member, args) {
  const half = platform[module]?.[member];
  if (!half) {
    throw Object.assign(new Error(`${module}.${member} has no web implementation`), { code: "ERR_REX_UNSUPPORTED_PLATFORM" });
  }
  return half(args);
}
var RexWebHost = {
  rex_web_platform_invoke(module, member, args) {
    return rexWebPlatformInvoke(module, member, args);
  }
};
function rexWebInvoke(module, member, args) {
  assertReady();
  return wasmInvoke(module, member, args);
}

// src/web/ready.ts
var readyPromise = null;
async function rexWebReady(options) {
  if (readyPromise)
    return readyPromise;
  readyPromise = load(options);
  return readyPromise;
}
async function load(options) {
  const glueUrl = options.glueUrl;
  const wasmUrl = options.wasmUrl ?? glueUrl.replace(/\.js(\?.*)?$/, "_bg.wasm$1");
  const glue = await import(glueUrl);
  const response = await fetch(wasmUrl);
  if (!response.ok)
    throw new Error(`failed to fetch ${wasmUrl}: ${response.status}`);
  await glue.default(response);
  if (typeof glue.rex_web_start === "function" && !glue.rex_web_start()) {
    throw new Error("rex_web_start returned false");
  }
  configureWebHost({
    invoke: (module, member, args) => glue.rex_web_invoke(module, member, args),
    platform: options.platform
  });
  globalThis.RexWebHost = RexWebHost;
}
// __tests__/web-fixture/web-fixture.web.ts
var WebFixture = {
  name: "WebFixture",
  add(a, b) {
    const w = new Writer;
    w.writeI32(a);
    w.writeI32(b);
    const bytes = rexWebInvoke("WebFixture", "add", w.toUint8Array());
    const r = new Reader(bytes);
    return r.readI32();
  },
  echo(text) {
    const w = new Writer;
    w.writeString(text);
    const bytes = rexWebInvoke("WebFixture", "echo", w.toUint8Array());
    const r = new Reader(bytes);
    return r.readString();
  },
  reversed(data) {
    const w = new Writer;
    w.writeBytes(data);
    const bytes = rexWebInvoke("WebFixture", "reversed", w.toUint8Array());
    const r = new Reader(bytes);
    return r.readBytes();
  },
  maybe(value) {
    const w = new Writer;
    w.writeOptional(value, (v) => {
      w.writeI32(v);
    });
    const bytes = rexWebInvoke("WebFixture", "maybe", w.toUint8Array());
    const r = new Reader(bytes);
    return r.readOptional(() => r.readI32());
  },
  sorted(values) {
    const w = new Writer;
    w.writeList(values, (v) => {
      w.writeI32(v);
    });
    const bytes = rexWebInvoke("WebFixture", "sorted", w.toUint8Array());
    const r = new Reader(bytes);
    return r.readList(() => r.readI32());
  },
  flip(value) {
    const w = new Writer;
    w.writeBool(value);
    const bytes = rexWebInvoke("WebFixture", "flip", w.toUint8Array());
    const r = new Reader(bytes);
    return r.readBool();
  },
  get label() {
    const bytes = rexWebInvoke("WebFixture", "label", new Uint8Array(0));
    const r = new Reader(bytes);
    return r.readString();
  }
};

// __tests__/web-fixture/platform.ts
var WebFixturePlatform = {
  WebFixture: {
    add(args) {
      const r = new Reader(args);
      const a = r.readI32();
      const b = r.readI32();
      const w = new Writer;
      w.writeI32(a + b);
      return w.toUint8Array();
    },
    echo(args) {
      const r = new Reader(args);
      const text = r.readString();
      const w = new Writer;
      w.writeString(text);
      return w.toUint8Array();
    },
    reversed(args) {
      const r = new Reader(args);
      const data = r.readBytes();
      const w = new Writer;
      w.writeBytes(data.slice().reverse());
      return w.toUint8Array();
    },
    maybe(args) {
      const r = new Reader(args);
      const value = r.readOptional(() => r.readI32());
      const w = new Writer;
      w.writeOptional(value, (v) => w.writeI32(v));
      return w.toUint8Array();
    },
    sorted(args) {
      const r = new Reader(args);
      const values = r.readList(() => r.readI32());
      values.sort((a, b) => a - b);
      const w = new Writer;
      w.writeList(values, (v) => w.writeI32(v));
      return w.toUint8Array();
    },
    flip(args) {
      const r = new Reader(args);
      const value = r.readBool();
      const w = new Writer;
      w.writeBool(!value);
      return w.toUint8Array();
    },
    label() {
      const w = new Writer;
      w.writeString("web-fixture");
      return w.toUint8Array();
    }
  }
};

// __tests__/web-fixture/browser-test.ts
var glueUrl = new URL("./.rex/web/rex_link.js", import.meta.url).href;
document.body.dataset.result = "pending";
try {
  await rexWebReady({ glueUrl, platform: WebFixturePlatform });
  if (WebFixture.add(1, 2) !== 3)
    throw new Error("add failed");
  if (WebFixture.echo("ok") !== "ok")
    throw new Error("echo failed");
  document.body.dataset.result = "ok";
} catch (error) {
  document.body.dataset.result = `error:${error}`;
}
