// Expo Modules 2.0 binary format (little-endian), matching crates/rex/src/codec.rs.

export class Writer {
  #bytes: number[] = [];

  writeI32(value: number) {
    const v = value | 0;
    this.#bytes.push(v & 0xff, (v >> 8) & 0xff, (v >> 16) & 0xff, (v >> 24) & 0xff);
  }

  writeBool(value: boolean) {
    this.#bytes.push(value ? 1 : 0);
  }

  writeF64(value: number) {
    const buf = new ArrayBuffer(8);
    new DataView(buf).setFloat64(0, value, true);
    this.#bytes.push(...new Uint8Array(buf));
  }

  writeString(value: string) {
    if ([...value].every((c) => c.charCodeAt(0) < 128)) {
      this.writeI32(value.length);
      for (const ch of value) this.#bytes.push(ch.charCodeAt(0));
      return;
    }
    const units = [...value].map((c) => c.charCodeAt(0));
    this.writeI32(-units.length);
    for (const unit of units) {
      this.#bytes.push(unit & 0xff, (unit >> 8) & 0xff);
    }
  }

  writeOptional<T>(value: T | null | undefined, write: (v: T) => void) {
    if (value === null || value === undefined) {
      this.#bytes.push(0);
      return;
    }
    this.#bytes.push(1);
    write(value);
  }

  writeBytes(value: Uint8Array) {
    this.writeI32(value.length);
    for (const byte of value) this.#bytes.push(byte);
  }

  writeDate(value: Date) {
    this.writeF64(value.getTime());
  }

  writeList<T>(values: T[], write: (v: T) => void) {
    this.writeI32(values.length);
    for (const value of values) write(value);
  }

  writeStringMap<T>(values: Record<string, T>, write: (v: T) => void) {
    const keys = Object.keys(values).sort();
    this.writeI32(keys.length);
    for (const key of keys) {
      this.writeString(key);
      write(values[key]!);
    }
  }

  writeRecord<T>(_value: T, _write: () => void) {
    throw new Error("structured records are not encoded on web yet");
  }

  toUint8Array() {
    return new Uint8Array(this.#bytes);
  }
}

export class Reader {
  #view: DataView;
  #pos = 0;

  constructor(bytes: Uint8Array) {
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
      for (let i = 0; i < len; i++) out += String.fromCharCode(this.#view.getUint8(this.#pos++));
      return out;
    }
    const count = -len;
    const units: number[] = [];
    for (let i = 0; i < count; i++) {
      units.push(this.#view.getUint16(this.#pos, true));
      this.#pos += 2;
    }
    return String.fromCharCode(...units);
  }

  readOptional<T>(read: () => T): T | null {
    if (this.#view.getUint8(this.#pos++) === 0) return null;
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

  readList<T>(read: () => T): T[] {
    const len = this.readI32();
    const out: T[] = [];
    for (let i = 0; i < len; i++) out.push(read());
    return out;
  }

  readStringMap<T>(read: () => T): Record<string, T> {
    const len = this.readI32();
    const out: Record<string, T> = {};
    for (let i = 0; i < len; i++) {
      const key = this.readString();
      out[key] = read();
    }
    return out;
  }

  readRecord<T>(read: () => T): T {
    return read();
  }
}

export function encodeAdd(a: number, b: number) {
  const w = new Writer();
  w.writeI32(a);
  w.writeI32(b);
  return w.toUint8Array();
}

export function decodeI32(bytes: Uint8Array) {
  return new Reader(bytes).readI32();
}