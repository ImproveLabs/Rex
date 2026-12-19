// Hermes floors. Compiled with hermesc -O and run by target/floors (runner.cpp), which
// provides F, now() in ms, gcNow(), heapAllocatedBytes(), log() and finish(failed).
// Uses uniform warmup, sample sizing, min/median/mean/p99/max/spread statistics,
// heap allocation bytes/op via Hermes Instrumentation, and shared Case IDs (`@hermes/...`).
(function () {
  var cases = [], sink = 0;
  var QUICK = typeof globalThis.QUICK !== "undefined";
  var ROUNDS = QUICK ? 5 : 31, WARM = QUICK ? 2 : 5, ROUND_MS = QUICK ? 2 : 8;

  function sorted(xs) { return xs.slice().sort(function (a, b) { return a - b; }); }
  function pct(s, p) { return s[Math.min(s.length - 1, Math.floor(p * (s.length - 1)))]; }
  function parseId(id) {
    var at = id.indexOf("@");
    var left = id.slice(0, at), right = id.slice(at + 1);
    var dot = left.indexOf("."), slash = right.indexOf("/");
    return {
      area: left.slice(0, dot),
      operation: left.slice(dot + 1),
      platform: slash >= 0 ? right.slice(0, slash) : right,
      mechanism: slash >= 0 ? right.slice(slash + 1) : "",
    };
  }
  function rec(id, samples, unit, allocBytes) {
    var s = sorted(samples);
    if (s.length > 12) s = s.slice(1, -1); // trim 1 extreme on each end, matching mitata
    var sum = 0;
    for (var i = 0; i < s.length; i++) sum += s[i];
    var min = s[0], med = pct(s, 0.5), mean = sum / s.length, p99 = pct(s, 0.99), max = s[s.length - 1];
    var m = parseId(id);
    var r = {
      id: id,
      area: m.area,
      operation: m.operation,
      platform: m.platform,
      mechanism: m.mechanism,
      unit: unit || "ns/op",
      min: min,
      median: med,
      mean: mean,
      max: max,
      spread: p99 - min,
      allocs_per_op: null,
      alloc_bytes_per_op: allocBytes != null && allocBytes >= 0 ? allocBytes : null,
      samples: s.length,
    };
    cases.push(r);
    log(id + " | min " + min.toFixed(2) + " | med " + med.toFixed(2) + " | spread " + r.spread.toFixed(2) + " " + r.unit + (r.alloc_bytes_per_op != null ? " | " + r.alloc_bytes_per_op.toFixed(1) + " B/op" : ""));
  }
  function bench(id, fn, per) {
    per = per || 1;
    var n = 16;
    for (;;) {
      var t = now(); sink ^= fn(n) | 0; var dt = now() - t;
      if (dt >= ROUND_MS / 4) { n = Math.max(1, Math.round(n * ROUND_MS / Math.max(dt, 1e-3))); break; }
      n *= 4;
    }
    for (var w = 0; w < WARM; w++) sink ^= fn(n) | 0;
    var samples = [];
    for (var r = 0; r < ROUNDS; r++) {
      var t0 = now(); sink ^= fn(n) | 0;
      samples.push((now() - t0) * 1e6 / (n * per));
    }
    var allocBytes = null;
    if (typeof heapAllocatedBytes === "function") {
      var an = Math.min(n, 2000);
      gcNow();
      var h0 = heapAllocatedBytes();
      sink ^= fn(an) | 0;
      var h1 = heapAllocatedBytes();
      if (h0 >= 0 && h1 >= h0) allocBytes = (h1 - h0) / (an * per);
    }
    rec(id, samples, "ns/op", allocBytes);
  }
  async function benchAsync(id, fn, n, rounds, unit, scale) {
    var effN = QUICK ? Math.max(1, Math.round(n / 4)) : n;
    rounds = QUICK ? 3 : rounds || 15;
    scale = scale || 1e6;
    for (var w = 0; w < (QUICK ? 1 : 3); w++) sink ^= (await fn(effN)) | 0;
    var samples = [];
    for (var r = 0; r < rounds; r++) {
      var t0 = now(); sink ^= (await fn(effN)) | 0;
      samples.push((now() - t0) * scale / effN);
    }
    rec(id, samples, unit || "ns/op", null);
  }
  function inFlight(start, total, width) {
    return new Promise(function (resolve) {
      var launched = 0, done = 0, sum = 0;
      function launch() { var i = launched++; start(i).then(function (v) { sum += v; if (++done === total) resolve(sum); else if (launched < total) launch(); }); }
      for (var k = 0; k < width && k < total; k++) launch();
    });
  }

  var A16 = "abcdefghijklmnop", U16 = "héllo wörld 日本語!", A1K = "";
  for (var i = 0; i < 1024; i++) A1K += String.fromCharCode(97 + i % 26);
  var strings = { "ascii-16": A16, "nonascii-16": U16, "ascii-1k": A1K };
  var scratch = new Uint8Array(F.scratch), f64 = new Float64Array(F.scratch), i32 = new Int32Array(F.scratch);

  async function main() {
    // 1. sync
    bench("call.rust-sync-noop@hermes/jsi-host-fn", function (n) { for (var i = 0; i < n; i++) F.noop(); return n; });
    var noop = F.noop, add = F.add;
    bench("call.rust-sync-noop@hermes/jsi-host-fn-local", function (n) { for (var i = 0; i < n; i++) noop(); return n; });
    bench("call.rust-sync-add@hermes/jsi-host-fn", function (n) { var s = 0; for (var i = 0; i < n; i++) s += F.add(i, 1); return s; });
    bench("call.rust-sync-add@hermes/jsi-host-fn-local", function (n) { var s = 0; for (var i = 0; i < n; i++) s += add(i, 1); return s; });
    bench("call.rust-sync-add-f64@hermes/jsi-host-fn", function (n) { var s = 0; for (var i = 0; i < n; i++) s += F.addF64(i, 0.5); return s; });
    function jsAdd(a, b) { return a + b; }
    bench("call.rust-sync-add@hermes/plain-js-ref", function (n) { var s = 0; for (var i = 0; i < n; i++) s += jsAdd(i, 1); return s; });
    var host = F.hostNew(5);
    bench("property.get-hostobject@hermes/jsi-host-object", function (n) { var s = 0; for (var i = 0; i < n; i++) s += host.value; return s; });

    // 2. strings
    var outs = [
      ["ascii-16", "jsi-create-ascii", F.outAscii16],
      ["ascii-1k", "jsi-create-ascii", F.outAscii1k],
      ["ascii-16", "jsi-create-utf8", F.outUtf8a16],
      ["nonascii-16", "jsi-create-utf8", F.outUtf8u16],
      ["ascii-1k", "jsi-create-utf8", F.outUtf8a1k],
      ["nonascii-16", "jsi-create-utf16", F.outUtf16u16],
      ["ascii-16", "jsi-cached-string", F.outCachedA16],
      ["nonascii-16", "jsi-cached-string", F.outCachedU16],
      ["ascii-1k", "jsi-cached-string", F.outCachedA1k],
    ];
    outs.forEach(function (c) {
      var f = c[2];
      if (f() !== strings[c[0]]) throw Error("out " + c[1]);
      bench("string.out-" + c[0] + "@hermes/" + c[1], function (n) { var s = 0; for (var i = 0; i < n; i++) s += f().length; return s; });
    });
    bench("string.out-ascii-16@hermes/jsi-scratch-from-char-code", function (n) { var s = 0; for (var i = 0; i < n; i++) s += String.fromCharCode.apply(null, scratch.subarray(0, F.outScratchA16())).length; return s; });
    ["ascii-16", "nonascii-16", "ascii-1k"].forEach(function (k) {
      var str = strings[k];
      bench("string.in-" + k + "@hermes/jsi-utf8", function (n) { var s = 0; for (var i = 0; i < n; i++) s += F.inUtf8(str); return s; });
      bench("string.in-" + k + "@hermes/jsi-utf16", function (n) { var s = 0; for (var i = 0; i < n; i++) s += F.inUtf16(str); return s; });
      bench("string.in-" + k + "@hermes/jsi-string-data", function (n) { var s = 0; for (var i = 0; i < n; i++) s += F.inStringData(str); return s; });
      if (k !== "nonascii-16") bench("string.in-" + k + "@hermes/char-code-at-scratch", function (n) { var s = 0; for (var i = 0; i < n; i++) { for (var j = 0; j < str.length; j++) scratch[j] = str.charCodeAt(j); s += F.inScratch(str.length); } return s; });
      if (F.echoUtf8(str) !== str || F.echoStringData(str) !== str) throw Error("echo " + k);
      bench("string.echo-" + k + "@hermes/jsi-utf8", function (n) { var s = 0; for (var i = 0; i < n; i++) s += F.echoUtf8(str).length; return s; });
      bench("string.echo-" + k + "@hermes/jsi-string-data", function (n) { var s = 0; for (var i = 0; i < n; i++) s += F.echoStringData(str).length; return s; });
    });

    // 3. bytes
    [1024, 65536].forEach(function (size) {
      var k = size === 1024 ? "1k" : "64k";
      bench("bytes.out-" + k + "@hermes/jsi-arraybuffer-copy", function (n) { var s = 0; for (var i = 0; i < n; i++) s += new Uint8Array(F.bytesCopy(size))[1]; return s; });
      bench("bytes.out-" + k + "@hermes/jsi-mutable-buffer-owned", function (n) { var s = 0; for (var i = 0; i < n; i++) s += new Uint8Array(F.bytesOwned(size))[1]; return s; });
      bench("bytes.out-" + k + "@hermes/jsi-mutable-buffer-external", function (n) { var s = 0; for (var i = 0; i < n; i++) s += new Uint8Array(F.bytesExternal(size))[1]; return s; });
      bench("bytes.out-" + k + "@hermes/jsi-scratch-in-place", function (n) { var s = 0; for (var i = 0; i < n; i++) { var len = F.bytesScratch(size); s += scratch[1] + scratch[len - 1]; } return s; });
      var input = new Uint8Array(size).fill(3);
      bench("bytes.in-" + k + "@hermes/jsi-arraybuffer-borrow", function (n) { var s = 0; for (var i = 0; i < n; i++) s += F.bytesIn(input.buffer); return s; });
      bench("bytes.in-" + k + "@hermes/jsi-arraybuffer-copy", function (n) { var s = 0; for (var i = 0; i < n; i++) s += F.bytesInCopy(input.buffer); return s; });
    });

    // 4. records
    F.setFactories(
      function (name, tags, active, score) { return { name: name, tags: tags, active: active, score: score }; },
      function (a, b, c, d, e, f, g, h, i, j) { return { a: a, b: b, c: c, d: d, e: e, f: f, g: g, h: h, i: i, j: j }; }
    );
    var r4 = { name: "river", tags: ["a", "bb"], active: true, score: 2.5 };
    var r10 = { a: 1, b: 2, c: 3.5, d: 4, e: 5, f: 6.25, g: 7, h: true, i: false, j: true };
    function same(x, y) { return JSON.stringify(x) === JSON.stringify(y); }
    [["jsi-set-property-name", F.rec4Names], ["jsi-set-property-propnameid", F.rec4Keys], ["jsi-cached-js-factory", F.rec4Factory]].forEach(function (c) {
      var f = c[1];
      if (!same(f(), r4)) throw Error("rec4 " + c[0]);
      bench("record.to-js@hermes/" + c[0], function (n) { var s = 0; for (var i = 0; i < n; i++) s += f().score; return s; });
    });
    function decode4() {
      F.rec4Scratch();
      var p = 0, nl = scratch[p++], name = String.fromCharCode.apply(null, scratch.subarray(p, p + nl)); p += nl;
      var tc = scratch[p++], tags = new Array(tc);
      for (var t = 0; t < tc; t++) { var l = scratch[p++]; tags[t] = String.fromCharCode.apply(null, scratch.subarray(p, p + l)); p += l; }
      return { name: name, tags: tags, active: scratch[p] === 1, score: f64[2] };
    }
    if (!same(decode4(), r4)) throw Error("decode4");
    bench("record.to-js@hermes/jsi-scratch-decode", function (n) { var s = 0; for (var i = 0; i < n; i++) s += decode4().score; return s; });
    [["jsi-set-property-name", F.rec10Names], ["jsi-set-property-propnameid", F.rec10Keys], ["jsi-cached-js-factory", F.rec10Factory]].forEach(function (c) {
      var f = c[1];
      if (!same(f(), r10)) throw Error("rec10 " + c[0]);
      bench("record.scalar-10-out@hermes/" + c[0], function (n) { var s = 0; for (var i = 0; i < n; i++) s += f().g; return s; });
    });
    function build10(d) { return { a: d[0], b: d[1], c: d[2], d: d[3], e: d[4], f: d[5], g: d[6], h: d[7] === 1, i: d[8] === 1, j: d[9] === 1 }; }
    bench("record.scalar-10-out@hermes/jsi-f64-scratch-build", function (n) { var s = 0; for (var i = 0; i < n; i++) { F.rec10Scratch(); s += build10(f64).g; } return s; });
    bench("record.scalar-10-out@hermes/plain-js-literal-ref", function (n) { var s = 0; for (var i = 0; i < n; i++) s += ({ a: 1, b: 2, c: 3.5, d: 4, e: 5, f: 6.25, g: i, h: true, i: false, j: true }).g; return s; });
    bench("record.mixed-in@hermes/jsi-get-property-name", function (n) { var s = 0; for (var i = 0; i < n; i++) s += F.read4Names(r4); return s; });
    bench("record.mixed-in@hermes/jsi-get-property-propnameid", function (n) { var s = 0; for (var i = 0; i < n; i++) s += F.read4Keys(r4); return s; });
    bench("record.mixed-in@hermes/jsi-spread-args", function (n) { var s = 0; for (var i = 0; i < n; i++) s += F.read4Args(r4.name, r4.tags, r4.active, r4.score); return s; });
    bench("record.scalar-10-in@hermes/jsi-get-property-name", function (n) { var s = 0; for (var i = 0; i < n; i++) s += F.read10Names(r10); return s; });
    bench("record.scalar-10-in@hermes/jsi-get-property-propnameid", function (n) { var s = 0; for (var i = 0; i < n; i++) s += F.read10Keys(r10); return s; });
    bench("record.scalar-10-in@hermes/jsi-spread-args", function (n) { var s = 0; for (var i = 0; i < n; i++) { var o = r10; s += F.read10Args(o.a, o.b, o.c, o.d, o.e, o.f, o.g, o.h, o.i, o.j); } return s; });
    bench("record.scalar-10-in@hermes/jsi-f64-scratch", function (n) { var s = 0; for (var i = 0; i < n; i++) { var o = r10; f64[0] = o.a; f64[1] = o.b; f64[2] = o.c; f64[3] = o.d; f64[4] = o.e; f64[5] = o.f; f64[6] = o.g; f64[7] = o.h ? 1 : 0; f64[8] = o.i ? 1 : 0; f64[9] = o.j ? 1 : 0; s += F.read10Scratch(); } return s; });

    // 7. closures
    var inc = function (x) { return x + 1; };
    bench("closure.native-to-js@hermes/jsi-function-call", function (n) { return F.callN(inc, n); });
    var c = F.makeClosure(1);
    bench("closure.js-to-native@hermes/jsi-host-fn-closure", function (n) { var s = 0; for (var i = 0; i < n; i++) s += c(i); return s; });
    bench("closure.create-native@hermes/jsi-create-host-fn", function (n) { var s = 0; for (var i = 0; i < n; i++) s += F.makeClosure(i)(i); return s; });
    bench("closure.create-native@hermes/js-arrow-capture", function (n) { var s = 0; for (var i = 0; i < n; i++) { var k = i; s += (function (x) { return add(x, k); })(i); } return s; });

    // 8. objects
    bench("object.rust-create@hermes/jsi-host-object", function (n) { var s = 0; for (var i = 0; i < n; i++) s += F.hostNew(i).value; return s; });
    bench("object.rust-create@hermes/jsi-native-state", function (n) { var s = 0; for (var i = 0; i < n; i++) s += F.stateGet(F.stateNew(i)); return s; });
    bench("object.rust-create@hermes/handle-explicit-free", function (n) { var s = 0; for (var i = 0; i < n; i++) { var h = F.handleNew(i); s += F.handleGet(h); F.handleFree(h); } return s; });
    if (typeof FinalizationRegistry !== "undefined") {
      var registry = new FinalizationRegistry(function (h) { F.handleFree(h); });
      bench("object.rust-create@hermes/handle-finalization-registry", function (n) { var s = 0; for (var i = 0; i < n; i++) { var o = { h: F.handleNew(i) }; registry.register(o, o.h); s += F.handleGet(o.h); } return s; });
    }
    var st = F.stateNew(3), held = F.hostNew(3), h3 = F.handleNew(3);
    bench("object.rust-method@hermes/jsi-host-object-method", function (n) { var s = 0; for (var i = 0; i < n; i++) s += held.get(); return s; });
    bench("object.rust-method@hermes/jsi-host-object-prop", function (n) { var s = 0; for (var i = 0; i < n; i++) s += held.value; return s; });
    bench("object.rust-method@hermes/jsi-native-state", function (n) { var s = 0; for (var i = 0; i < n; i++) s += F.stateGet(st); return s; });
    bench("object.rust-method@hermes/handle", function (n) { var s = 0; for (var i = 0; i < n; i++) s += F.handleGet(h3); return s; });

    // 5. async
    function each(v) { return new Promise(function (r) { F.asyncEach(v, r); }); }
    function batch(v) { return new Promise(function (r) { F.asyncBatch(v, r); }); }
    function one(fn) { return async function (n) { var s = 0; for (var i = 0; i < n; i++) s += await fn(i); return s; }; }
    await benchAsync("async.one-at-a-time@hermes/loop-task-per-completion", one(each), 2000);
    await benchAsync("async.in-flight-256@hermes/loop-task-per-completion", function (n) { return inFlight(each, n, 256); }, 20000);
    await benchAsync("async.one-at-a-time@hermes/loop-task-batched-queue", one(batch), 2000);
    await benchAsync("async.in-flight-256@hermes/loop-task-batched-queue", function (n) { return inFlight(batch, n, 256); }, 20000);
    await benchAsync("async.ready@hermes/jsi-cached-promise-resolve", one(F.readyPromise), 20000);
    await benchAsync("async.ready@hermes/await-sync-result", one(function (i) { return F.add(i, 1); }), 20000);
    function chain(fn) { return function (n) { return new Promise(function (resolve) { var s = 0, i = 0; function step(v) { s += v; if (++i === n) resolve(s); else fn(i).then(step); } fn(0).then(function (v) { s = 0; step(v); }); }); }; }
    await benchAsync("async.ready@hermes/then-chain-promise-resolve", chain(F.readyPromise), 20000);
    await benchAsync("async.ready@hermes/promise-resolve-sync", one(function (i) { return Promise.resolve(F.add(i, 1)); }), 20000);

    // 6. events
    var N = 100000;
    var modes = [[0, "loop-task-per-event"], [1, "loop-task-batch-call-per-event"], [2, "loop-task-batch-shared-i32"]];
    for (var mi = 0; mi < modes.length; mi++) {
      var mode = modes[mi][0];
      await benchAsync("event.events-100k@hermes/" + modes[mi][1], function () {
        return new Promise(function (resolve, reject) {
          var seen = 0;
          function handler(v) { if (v !== seen) reject(Error("order")); if (++seen === N) resolve(seen); }
          F.events(mode === 2 ? function (count) { for (var k = 0; k < count; k++) handler(i32[k]); } : handler, N, mode);
        });
      }, 1, 11, "ms/100k", 1);
    }
    log(JSON.stringify({ host: "hermes", sink: sink, cases: cases }));
  }
  main().then(function () { finish(false); }, function (e) { log(String(e) + "\n" + e.stack); finish(true); });
})();
