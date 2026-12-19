// Synchronous native floors in Bun and Node, backed by mitata.
// Usage: bun|node bench/native.mjs <group> [--exp] [--filter=regexp]
//   groups: sync strings bytes records closures objects
import { existsSync } from "node:fs";
import { createRequire } from "node:module";
import { bench, benchAsync, configure, do_not_optimize, immediate, report } from "./lib.mjs";

const require = createRequire(import.meta.url);
const root = new URL("..", import.meta.url).pathname;
const isBun = typeof Bun !== "undefined";
const host = isBun ? "bun" : "node";
const group = process.argv[2] ?? "sync";
const exp = process.argv.includes("--exp");
const filter = process.argv.find((a) => a.startsWith("--filter="));
configure({ filter: filter ? new RegExp(filter.slice(9)) : null });

const m = require(root + (exp ? "build/floor_exp.node" : "build/floor.node"));
const napi = exp ? "napi-exp" : "napi";
const v8Path = root + "build/v8fast.node";
const v8 = !isBun && existsSync(v8Path) ? require(v8Path) : null;
const libPath = root + "build/libfloor_ffi." + (process.platform === "darwin" ? "dylib" : "so");

let bunffi = null, bun = null, nodeffi = null, nffi = null;
if (isBun) {
  bunffi = await import("bun:ffi");
  const { FFIType: T } = bunffi;
  bun = bunffi.dlopen(libPath, {
    noop: { args: [], returns: T.void },
    add: { args: [T.i32, T.i32], returns: T.i32 },
    add_f64: { args: [T.f64, T.f64], returns: T.f64 },
    scratch: { args: [], returns: T.ptr },
    str_a16: { args: [], returns: T.ptr },
    str_u16: { args: [], returns: T.ptr },
    str_a1k: { args: [], returns: T.ptr },
    src: { args: [], returns: T.ptr },
    out_scratch_a16: { args: [], returns: T.i32 },
    out_scratch_u16: { args: [], returns: T.i32 },
    out_scratch_a1k: { args: [], returns: T.i32 },
    in_ptr: { args: [T.ptr, T.i32], returns: T.i32 },
    in_scratch: { args: [T.i32], returns: T.i32 },
    bytes_scratch: { args: [T.i32], returns: T.i32 },
    rec10_scratch: { args: [], returns: T.void },
    read10_args: { args: [T.f64, T.f64, T.f64, T.f64, T.f64, T.f64, T.f64, T.i32, T.i32, T.i32], returns: T.i32 },
    read10_scratch: { args: [], returns: T.i32 },
    state_scratch: { args: [], returns: T.void },
    call_n: { args: [T.function, T.i32], returns: T.i32 },
  }).symbols;
} else {
  try {
    nodeffi = await import("node:ffi");
    nffi = nodeffi.dlopen(libPath, {
      noop: { arguments: [], return: "void" },
      add: { arguments: ["int32", "int32"], return: "int32" },
      add_f64: { arguments: ["double", "double"], return: "double" },
      in_cstring: { arguments: ["string"], return: "int32" },
      in_ptr: { arguments: ["buffer", "int32"], return: "int32" },
      in_scratch: { arguments: ["int32"], return: "int32" },
      str_a16: { arguments: [], return: "pointer" },
      scratch: { arguments: [], return: "pointer" },
      out_scratch_a16: { arguments: [], return: "int32" },
      out_scratch_a1k: { arguments: [], return: "int32" },
      read10_args: { arguments: ["double", "double", "double", "double", "double", "double", "double", "int32", "int32", "int32"], return: "int32" },
      call_n: { arguments: ["function", "int32"], return: "int32" },
    }).functions;
  } catch (e) {
    console.error("node:ffi unavailable:", e.message);
  }
}

const A16 = "abcdefghijklmnop";
const U16 = "héllo wörld 日本語!";
const A1K = Array.from({ length: 1024 }, (_, i) => String.fromCharCode(97 + (i % 26))).join("");
const strings = { "ascii-16": A16, "nonascii-16": U16, "ascii-1k": A1K };
const scratch = new Uint8Array(m.scratch);
const scratchBuf = Buffer.from(m.scratch);
const scratchF64 = new Float64Array(m.scratch);
const te = new TextEncoder(), td = new TextDecoder();
let counter = 0;

if (group === "sync") {
  const K = 1024;
  await bench(`call.sync-noop@${host}/${napi}`, () => { for (let i = 0; i < K; i++) m.noop(); return do_not_optimize(K); }, { per: K });
  await bench(`call.sync-add@${host}/${napi}`, () => { let s = 0; for (let i = 0; i < K; i++) s += m.add(i, 1); return do_not_optimize(s); }, { per: K });
  await bench(`call.sync-add-f64@${host}/${napi}`, () => { let s = 0; for (let i = 0; i < K; i++) s += m.add_f64(i, 0.5); return do_not_optimize(s); }, { per: K });
  if (bun) {
    await bench(`call.sync-noop@${host}/bun-ffi`, () => { for (let i = 0; i < K; i++) bun.noop(); return do_not_optimize(K); }, { per: K });
    await bench(`call.sync-add@${host}/bun-ffi`, () => { let s = 0; for (let i = 0; i < K; i++) s += bun.add(i, 1); return do_not_optimize(s); }, { per: K });
    await bench(`call.sync-add-f64@${host}/bun-ffi`, () => { let s = 0; for (let i = 0; i < K; i++) s += bun.add_f64(i, 0.5); return do_not_optimize(s); }, { per: K });
  }
  if (nffi) {
    await bench(`call.sync-noop@${host}/node-ffi`, () => { for (let i = 0; i < K; i++) nffi.noop(); return do_not_optimize(K); }, { per: K });
    await bench(`call.sync-add@${host}/node-ffi`, () => { let s = 0; for (let i = 0; i < K; i++) s += nffi.add(i, 1); return do_not_optimize(s); }, { per: K });
  }
  if (v8) {
    await bench(`call.sync-noop@${host}/v8-callback`, () => { for (let i = 0; i < K; i++) v8.slowNoop(); return do_not_optimize(K); }, { per: K });
    await bench(`call.sync-noop@${host}/v8-fast-api`, () => { for (let i = 0; i < K; i++) v8.fastNoop(); return do_not_optimize(K); }, { per: K });
    await bench(`call.sync-add@${host}/v8-callback`, () => { let s = 0; for (let i = 0; i < K; i++) s += v8.slowAdd(i, 1); return do_not_optimize(s); }, { per: K });
    await bench(`call.sync-add@${host}/v8-fast-api`, () => { let s = 0; for (let i = 0; i < K; i++) s += v8.fastAdd(i, 1); return do_not_optimize(s); }, { per: K });
  }
  const jsAdd = (a, b) => a + b;
  await bench(`call.sync-add@${host}/plain-js-ref`, () => { let s = 0; for (let i = 0; i < K; i++) s += jsAdd(i, 1); return do_not_optimize(s); }, { per: K });
}

if (group === "strings") {
  const cases = [
    ["ascii-16", "utf8", m.out_utf8_a16], ["nonascii-16", "utf8", m.out_utf8_u16], ["ascii-1k", "utf8", m.out_utf8_a1k],
    ["ascii-16", "latin1", m.out_latin1_a16], ["ascii-1k", "latin1", m.out_latin1_a1k],
    ["ascii-16", "utf16", m.out_utf16_a16], ["nonascii-16", "utf16", m.out_utf16_u16], ["ascii-1k", "utf16", m.out_utf16_a1k],
    ["ascii-16", "external-latin1", m.out_ext_latin1_a16], ["ascii-1k", "external-latin1", m.out_ext_latin1_a1k],
    ["nonascii-16", "external-utf16", m.out_ext_utf16_u16], ["ascii-1k", "external-utf16", m.out_ext_utf16_a1k],
    ["ascii-16", "property-key-utf8", m.out_key_utf8_a16], ["ascii-16", "property-key-latin1", m.out_key_latin1_a16],
    ["nonascii-16", "property-key-utf16", m.out_key_utf16_u16],
    ["ascii-16", "cached-napi-ref", m.out_cached_a16], ["nonascii-16", "cached-napi-ref", m.out_cached_u16],
    ["ascii-1k", "cached-napi-ref", m.out_cached_a1k],
  ];
  for (const [k, mech, f] of cases) {
    if (f(m).length === 0) throw Error("empty");
    await bench(`string.out-${k}@${host}/${napi}-${mech}`, () => do_not_optimize(f().length));
  }
  const outs = { "ascii-16": m.out_scratch_a16, "nonascii-16": m.out_scratch_u16, "ascii-1k": m.out_scratch_a1k };
  for (const k of ["ascii-16", "nonascii-16", "ascii-1k"]) {
    const f = outs[k];
    if (td.decode(scratch.subarray(0, f())) !== strings[k]) throw Error("scratch decode " + k);
    await bench(`string.out-${k}@${host}/${napi}-scratch-text-decoder`, () => do_not_optimize(td.decode(scratch.subarray(0, f())).length));
    await bench(`string.out-${k}@${host}/${napi}-scratch-utf8-slice`, () => do_not_optimize(scratchBuf.utf8Slice(0, f()).length));
    if (k !== "nonascii-16") {
      await bench(`string.out-${k}@${host}/${napi}-scratch-latin1-slice`, () => do_not_optimize(scratchBuf.latin1Slice(0, f()).length));
      await bench(`string.out-${k}@${host}/${napi}-scratch-from-char-code`, () => do_not_optimize(String.fromCharCode.apply(null, scratch.subarray(0, f())).length));
    }
  }
  if (bun) {
    const { CString } = bunffi;
    const ptrs = { "ascii-16": bun.str_a16(), "nonascii-16": bun.str_u16(), "ascii-1k": bun.str_a1k() };
    for (const k of ["ascii-16", "nonascii-16", "ascii-1k"]) {
      const p = ptrs[k];
      if (new CString(p).toString() !== strings[k]) throw Error("CString " + k);
      await bench(`string.out-${k}@${host}/bun-ffi-cstring`, () => do_not_optimize(new CString(p).length));
    }
    const bunScratch = new Uint8Array(bunffi.toArrayBuffer(bun.scratch(), 0, 1 << 20));
    const bunBuf = Buffer.from(bunScratch.buffer);
    await bench(`string.out-ascii-16@${host}/bun-ffi-scratch-latin1`, () => do_not_optimize(bunBuf.latin1Slice(0, bun.out_scratch_a16()).length));
    await bench(`string.out-nonascii-16@${host}/bun-ffi-scratch-utf8`, () => do_not_optimize(bunBuf.utf8Slice(0, bun.out_scratch_u16()).length));
    await bench(`string.out-ascii-1k@${host}/bun-ffi-scratch-latin1`, () => do_not_optimize(bunBuf.latin1Slice(0, bun.out_scratch_a1k()).length));
  }
  if (nffi) {
    const p = nffi.str_a16();
    await bench(`string.out-ascii-16@${host}/node-ffi-to-string`, () => do_not_optimize(nodeffi.toString(p).length));
  }
  if (v8) {
    await bench(`string.out-ascii-16@${host}/v8-new-from-one-byte`, () => do_not_optimize(v8.outOneByte16().length));
    await bench(`string.out-ascii-1k@${host}/v8-new-from-one-byte`, () => do_not_optimize(v8.outOneByte1K().length));
    await bench(`string.out-ascii-16@${host}/v8-new-from-utf8`, () => do_not_optimize(v8.outUtf8_16().length));
  }

  // JS -> native
  for (const k of ["ascii-16", "nonascii-16", "ascii-1k"]) {
    const str = strings[k];
    await bench(`string.in-${k}@${host}/${napi}-utf8-stack`, () => do_not_optimize(m.in_utf8(str)));
    await bench(`string.in-${k}@${host}/${napi}-utf8-malloc`, () => do_not_optimize(m.in_utf8_twice(str)));
    await bench(`string.in-${k}@${host}/${napi}-utf16`, () => do_not_optimize(m.in_utf16(str)));
    if (k !== "nonascii-16") await bench(`string.in-${k}@${host}/${napi}-latin1`, () => do_not_optimize(m.in_latin1(str)));
    await bench(`string.in-${k}@${host}/${napi}-encode-into-scratch`, () => do_not_optimize(m.in_scratch(te.encodeInto(str, scratch).written)));
    await bench(`string.in-${k}@${host}/${napi}-utf8-write-scratch`, () => do_not_optimize(m.in_scratch(scratchBuf.utf8Write(str, 0))));
    if (k !== "nonascii-16") await bench(`string.in-${k}@${host}/${napi}-latin1-write-scratch`, () => do_not_optimize(m.in_scratch(scratchBuf.latin1Write(str, 0))));
    if (bun) await bench(`string.in-${k}@${host}/bun-ffi-encode-into-ptr`, () => do_not_optimize(bun.in_ptr(scratch, te.encodeInto(str, scratch).written)));
    if (nffi) await bench(`string.in-${k}@${host}/node-ffi-string-arg`, () => do_not_optimize(nffi.in_cstring(str)));
    if (v8) {
      await bench(`string.in-${k}@${host}/v8-value-view`, () => do_not_optimize(v8.slowStrIn(str)));
      await bench(`string.in-${k}@${host}/v8-fast-api-value-view`, () => do_not_optimize(v8.fastStrIn(str)));
      await bench(`string.in-${k}@${host}/v8-write-utf8`, () => do_not_optimize(v8.slowStrInUtf8(str)));
      await bench(`string.in-${k}@${host}/v8-fast-api-write-utf8`, () => do_not_optimize(v8.fastStrInUtf8(str)));
    }
  }

  // Round trip (echo)
  for (const k of ["ascii-16", "nonascii-16", "ascii-1k"]) {
    const str = strings[k];
    if (m.echo_utf8(str) !== str) throw Error("echo");
    await bench(`string.echo-${k}@${host}/${napi}-utf8`, () => do_not_optimize(m.echo_utf8(str).length));
    await bench(`string.echo-${k}@${host}/${napi}-utf16`, () => do_not_optimize(m.echo_utf16(str).length));
    if (k !== "nonascii-16") await bench(`string.echo-${k}@${host}/${napi}-latin1`, () => do_not_optimize(m.echo_latin1(str).length));
    await bench(`string.echo-${k}@${host}/${napi}-utf8-scratch`, () => {
      const len = scratchBuf.utf8Write(str, 0);
      m.in_scratch(len);
      return do_not_optimize(scratchBuf.utf8Slice(0, len).length);
    });
    if (bun) {
      const bb = Buffer.from(bunffi.toArrayBuffer(bun.scratch(), 0, 1 << 20));
      await bench(`string.echo-${k}@${host}/bun-ffi-utf8-scratch`, () => {
        const len = bb.utf8Write(str, 0);
        bun.in_scratch(len);
        return do_not_optimize(bb.utf8Slice(0, len).length);
      });
      if (k !== "nonascii-16") {
        await bench(`string.echo-${k}@${host}/bun-ffi-latin1-scratch`, () => {
          const len = bb.latin1Write(str, 0);
          bun.in_scratch(len);
          return do_not_optimize(bb.latin1Slice(0, len).length);
        });
      }
    }
    if (v8) await bench(`string.echo-${k}@${host}/v8-value-view`, () => do_not_optimize(v8.echo(str).length));
  }
}

if (group === "bytes") {
  for (const size of [1024, 65536]) {
    const k = size === 1024 ? "1k" : "64k";
    await bench(`bytes.out-${k}@${host}/${napi}-buffer-copy`, () => do_not_optimize(m.bytes_buffer_copy(size)[1]));
    await bench(`bytes.out-${k}@${host}/${napi}-arraybuffer-copy`, () => do_not_optimize(m.bytes_ab_copy(size)[1]));
    await bench(`bytes.out-${k}@${host}/${napi}-external-arraybuffer`, () => do_not_optimize(m.bytes_ext_ab(size)[1]));
    await bench(`bytes.out-${k}@${host}/${napi}-external-buffer`, () => do_not_optimize(m.bytes_ext_buffer(size)[1]));
    await bench(`bytes.out-${k}@${host}/${napi}-scratch-in-place`, () => {
      const len = m.bytes_scratch(size);
      return do_not_optimize(scratch[1] + scratch[len - 1]);
    });
    await bench(`bytes.out-${k}@${host}/${napi}-scratch-slice`, () => do_not_optimize(scratch.slice(0, m.bytes_scratch(size))[1]));
    if (bun) {
      const srcPtr = bun.src();
      await bench(`bytes.out-${k}@${host}/bun-ffi-to-array-buffer`, () => do_not_optimize(new Uint8Array(bunffi.toArrayBuffer(srcPtr, 0, size))[1]));
    }
    const input = new Uint8Array(size).fill(3), inputBuf = Buffer.alloc(size, 3);
    await bench(`bytes.in-${k}@${host}/${napi}-typedarray-borrow`, () => do_not_optimize(m.bytes_in_view(input)));
    await bench(`bytes.in-${k}@${host}/${napi}-typedarray-copy`, () => do_not_optimize(m.bytes_in_copy(input)));
    await bench(`bytes.in-${k}@${host}/${napi}-buffer-borrow`, () => do_not_optimize(m.bytes_in_buffer(inputBuf)));
    await bench(`bytes.in-${k}@${host}/${napi}-scratch-set`, () => { scratch.set(input); return do_not_optimize(m.bytes_in_scratch(size)); });
    if (bun) await bench(`bytes.in-${k}@${host}/bun-ffi-ptr-borrow`, () => do_not_optimize(bun.in_ptr(input, size)));
    if (nffi) await bench(`bytes.in-${k}@${host}/node-ffi-buffer-borrow`, () => do_not_optimize(nffi.in_ptr(inputBuf, size)));
  }
}

if (group === "records") {
  m.set_factories(
    (name, tags, active, score) => ({ name, tags, active, score }),
    (a, b, c, d, e, f, g, h, i, j) => ({ a, b, c, d, e, f, g, h, i, j }),
  );
  const r4 = { name: "river", tags: ["a", "bb"], active: true, score: 2.5 };
  const r10 = { a: 1, b: 2, c: 3.5, d: 4, e: 5, f: 6.25, g: 7, h: true, i: false, j: true };
  const same = (x, y) => JSON.stringify(x) === JSON.stringify(y);
  const out4 = [
    ["set-named-property", m.rec4_named],
    ["cached-keys-set-property", m.rec4_keys],
    ["define-properties-utf8", m.rec4_define],
    ["define-properties-cached-keys", m.rec4_define_keys],
    ["create-object-with-properties", m.rec4_with_props],
    ["cached-js-factory", m.rec4_factory],
  ];
  for (const [mech, f] of out4) {
    if (!same(f(), r4)) throw Error("rec4 " + mech);
    await bench(`record.to-js@${host}/${napi}-${mech}`, () => do_not_optimize(f().score));
  }
  await bench(`record.to-js@${host}/${napi}-array-js-build`, () => {
    const a = m.rec4_array();
    return do_not_optimize(({ name: a[0], tags: a[1], active: a[2], score: a[3] }).score);
  });
  const dv = new DataView(m.scratch);
  const decode4 = () => {
    m.rec4_scratch();
    let p = 0;
    const nl = scratch[p++]; const name = scratchBuf.latin1Slice(p, p + nl); p += nl;
    const tc = scratch[p++]; const tags = new Array(tc);
    for (let t = 0; t < tc; t++) { const l = scratch[p++]; tags[t] = scratchBuf.latin1Slice(p, p + l); p += l; }
    return { name, tags, active: scratch[p] === 1, score: dv.getFloat64(16, true) };
  };
  if (!same(decode4(), r4)) throw Error("decode4");
  await bench(`record.to-js@${host}/${napi}-scratch-decode`, () => do_not_optimize(decode4().score));

  const out10 = [
    ["set-named-property", m.rec10_named],
    ["cached-keys-set-property", m.rec10_keys],
    ["define-properties-utf8", m.rec10_define],
    ["define-properties-cached-keys", m.rec10_define_keys],
    ["create-object-with-properties", m.rec10_with_props],
    ["cached-js-factory", m.rec10_factory],
  ];
  for (const [mech, f] of out10) {
    if (!same(f(), r10)) throw Error("rec10 " + mech);
    await bench(`record.scalar-10-out@${host}/${napi}-${mech}`, () => do_not_optimize(f().g));
  }
  await bench(`record.scalar-10-out@${host}/${napi}-array-js-build`, () => {
    const a = m.rec10_array();
    return do_not_optimize(({ a: a[0], b: a[1], c: a[2], d: a[3], e: a[4], f: a[5], g: a[6], h: a[7], i: a[8], j: a[9] }).g);
  });
  const build10 = (d) => ({ a: d[0], b: d[1], c: d[2], d: d[3], e: d[4], f: d[5], g: d[6], h: d[7] === 1, i: d[8] === 1, j: d[9] === 1 });
  m.rec10_scratch();
  if (!same(build10(scratchF64), r10)) throw Error("build10");
  await bench(`record.scalar-10-out@${host}/${napi}-f64-scratch-build`, () => { m.rec10_scratch(); return do_not_optimize(build10(scratchF64).g); });
  await bench(`record.scalar-10-out@${host}/${napi}-f64-scratch-no-obj`, () => { m.rec10_scratch(); return do_not_optimize(scratchF64[6] + scratchF64[9]); });
  if (bun) {
    const f64 = new Float64Array(bunffi.toArrayBuffer(bun.scratch(), 0, 80));
    await bench(`record.scalar-10-out@${host}/bun-ffi-f64-scratch-build`, () => { bun.rec10_scratch(); return do_not_optimize(build10(f64).g); });
  }
  if (v8) {
    if (!same(v8.rec10New(), r10)) throw Error("v8 rec10");
    await bench(`record.scalar-10-out@${host}/v8-object-new-props`, () => do_not_optimize(v8.rec10New().g));
    await bench(`record.scalar-10-out@${host}/v8-create-data-property`, () => do_not_optimize(v8.rec10Set().g));
  }
  await bench(`record.scalar-10-out@${host}/plain-js-literal-ref`, () => do_not_optimize(({ a: 1, b: 2, c: 3.5, d: 4, e: 5, f: 6.25, g: counter++, h: true, i: false, j: true }).g));

  // BenchState (8 fields)
  const state = { bundleId: "com.example.launcher", frontmostBundleId: "com.example.launcher", role: "AXTextField", placeholder: "Search for apps and commands...", description: null, focused: true, value: "hello", windowOpen: true };
  m.set_state_factory((bundleId, frontmostBundleId, role, placeholder, description, focused, value, windowOpen) => ({ bundleId, frontmostBundleId, role, placeholder, description, focused, value, windowOpen }));
  const decodeState = (bytes, b) => {
    let p = 0;
    const str = () => { const n = bytes[p++]; if (n === 255) return null; const v = b.utf8Slice(p, p + n); p += n; return v; };
    const bundleId = str(), frontmostBundleId = str(), role = str(), placeholder = str(), description = str(), value = str();
    const focused = bytes[p++] === 1, w = bytes[p++];
    return { bundleId, frontmostBundleId, role, placeholder, description, focused, value, windowOpen: w === 2 ? null : w === 1 };
  };
  for (const [mech, f] of [
    ["cached-js-factory", m.state_factory],
    ["create-object-with-properties", m.state_with_props],
    ["scratch-utf8-decode", () => { m.state_scratch(); return decodeState(scratch, scratchBuf); }],
  ]) {
    if (!same(f(), state)) throw Error("state " + mech);
    await bench(`record.state-out@${host}/${napi}-${mech}`, () => do_not_optimize(f().role.length));
  }
  if (bun) {
    const bb = Buffer.from(bunffi.toArrayBuffer(bun.scratch(), 0, 1 << 20)), bu = new Uint8Array(bb.buffer, bb.byteOffset, 1 << 20);
    const f = () => { bun.state_scratch(); return decodeState(bu, bb); };
    if (!same(f(), state)) throw Error("bun state");
    await bench(`record.state-out@${host}/bun-ffi-scratch-utf8-decode`, () => do_not_optimize(f().role.length));
  }

  // JS -> native
  if (m.read4_named(r4) !== m.read4_keys(r4) || m.read4_args(r4.name, r4.tags, r4.active, r4.score) !== m.read4_named(r4)) throw Error("read4");
  await bench(`record.mixed-in@${host}/${napi}-get-named-property`, () => do_not_optimize(m.read4_named(r4)));
  await bench(`record.mixed-in@${host}/${napi}-cached-keys-get-property`, () => do_not_optimize(m.read4_keys(r4)));
  await bench(`record.mixed-in@${host}/${napi}-spread-args`, () => do_not_optimize(m.read4_args(r4.name, r4.tags, r4.active, r4.score)));
  await bench(`record.scalar-10-in@${host}/${napi}-get-named-property`, () => do_not_optimize(m.read10_named(r10)));
  await bench(`record.scalar-10-in@${host}/${napi}-cached-keys-get-property`, () => do_not_optimize(m.read10_keys(r10)));
  await bench(`record.scalar-10-in@${host}/${napi}-spread-args`, () => {
    const o = r10;
    return do_not_optimize(m.read10_args(o.a, o.b, o.c, o.d, o.e, o.f, o.g, o.h, o.i, o.j));
  });
  const write10 = (o, d) => { d[0] = o.a; d[1] = o.b; d[2] = o.c; d[3] = o.d; d[4] = o.e; d[5] = o.f; d[6] = o.g; d[7] = o.h ? 1 : 0; d[8] = o.i ? 1 : 0; d[9] = o.j ? 1 : 0; };
  await bench(`record.scalar-10-in@${host}/${napi}-f64-scratch`, () => { write10(r10, scratchF64); return do_not_optimize(m.read10_scratch()); });
  if (bun) {
    const f64 = new Float64Array(bunffi.toArrayBuffer(bun.scratch(), 0, 80));
    await bench(`record.scalar-10-in@${host}/bun-ffi-spread-args`, () => {
      const o = r10;
      return do_not_optimize(bun.read10_args(o.a, o.b, o.c, o.d, o.e, o.f, o.g, o.h ? 1 : 0, o.i ? 1 : 0, o.j ? 1 : 0));
    });
    await bench(`record.scalar-10-in@${host}/bun-ffi-f64-scratch`, () => { write10(r10, f64); return do_not_optimize(bun.read10_scratch()); });
  }
  if (nffi) {
    await bench(`record.scalar-10-in@${host}/node-ffi-spread-args`, () => {
      const o = r10;
      return do_not_optimize(nffi.read10_args(o.a, o.b, o.c, o.d, o.e, o.f, o.g, o.h ? 1 : 0, o.i ? 1 : 0, o.j ? 1 : 0));
    });
  }
}

if (group === "closures") {
  const f = (x) => x + 1;
  if (m.call_n(f, 10) !== 55) throw Error("call_n");
  await bench(`closure.native-to-js@${host}/${napi}-call-function`, () => do_not_optimize(m.call_n(f, 1000)), { per: 1000 });
  m.set_fn(f);
  await bench(`closure.native-to-js@${host}/${napi}-held-ref`, () => do_not_optimize(m.call_ref_n(1000)), { per: 1000 });
  if (bun) {
    const cb = new bunffi.JSCallback(f, { args: ["i32"], returns: "i32" });
    if (bun.call_n(cb.ptr, 10) !== 55) throw Error("bun call_n");
    await bench(`closure.native-to-js@${host}/bun-ffi-js-callback`, () => do_not_optimize(bun.call_n(cb.ptr, 1000)), { per: 1000 });
  }
  if (nffi) {
    const lib = new nodeffi.DynamicLibrary(libPath);
    const cb = lib.registerCallback({ arguments: ["int32"], return: "int32" }, f);
    await bench(`closure.native-to-js@${host}/node-ffi-callback`, () => do_not_optimize(nffi.call_n(cb, 1000)), { per: 1000 });
  }
  const c = m.make_closure();
  await bench(`closure.js-to-native@${host}/${napi}-create-function-data`, () => do_not_optimize(c(counter++)));
  const wrapped = (x) => m.add(x, 1);
  await bench(`closure.js-to-native@${host}/${napi}-js-arrow`, () => do_not_optimize(wrapped(counter++)));
  await bench(`closure.create-native@${host}/${napi}-create-function-finalizer`, () => do_not_optimize(m.make_closure()(counter++)));
  await bench(`closure.create-native@${host}/${napi}-create-function-static`, () => do_not_optimize(m.make_closure_static()(counter++)));
  await bench(`closure.create-native@${host}/${napi}-js-arrow-capture`, () => { const k = counter++; return do_not_optimize(((x) => m.add(x, k))(k)); });
}

if (group === "objects") {
  const { Native, NativeNoFinalizer } = m;
  const registry = new FinalizationRegistry((h) => m.handle_free(h));
  const create = async (mech, fn) =>
    benchAsync(`object.rust-create@${host}/${napi}-${mech}`, async (n) => { const s = fn(n); await immediate(); return s; }, { n: 20000 });
  await create("wrap-finalizer", (n) => { let s = 0; for (let i = 0; i < n; i++) s += new Native(i).get(); return s; });
  await create("wrap-no-finalizer", (n) => { let s = 0; for (let i = 0; i < n; i++) s += new NativeNoFinalizer().get(); return s; });
  await create("external-finalizer", (n) => { let s = 0; for (let i = 0; i < n; i++) s += m.external_get(m.external_new(i)); return s; });
  await create("handle-explicit-free", (n) => { let s = 0; for (let i = 0; i < n; i++) { const h = m.handle_new(i); s += m.handle_get(h); m.handle_free(h); } return s; });
  await create("handle-finalization-registry", (n) => { let s = 0; for (let i = 0; i < n; i++) { const o = { h: m.handle_new(i) }; registry.register(o, o.h); s += m.handle_get(o.h); } return s; });
  const w = new Native(3), e = m.external_new(3), h = m.handle_new(3);
  await bench(`object.rust-method@${host}/${napi}-unwrap`, () => do_not_optimize(w.get()));
  await bench(`object.rust-method@${host}/${napi}-external`, () => do_not_optimize(m.external_get(e)));
  await bench(`object.rust-method@${host}/${napi}-handle`, () => do_not_optimize(m.handle_get(h)));
}

console.log(JSON.stringify(report({ host, version: isBun ? Bun.version : process.version, group, exp })));
