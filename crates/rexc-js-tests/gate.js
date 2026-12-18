(async function () {
  const m = expo.modules.Life;
  // Compare the compiled declaration against the fingerprint in Downloads.gen.ts.
  check(expo.modules.Downloads.__rexcFingerprint === "df7a9687b3202cb4", "fingerprint");
  function check(ok, label) { if (!ok) throw Error(label); }
  function signal(reason) {
    return {
      reason, aborted: false, handler: null,
      addEventListener(type, fn) { check(type === 'abort' && !this.handler, 'add'); this.handler = fn; },
      removeEventListener(type, fn) { check(type === 'abort' && fn === this.handler, 'remove'); this.handler = null; },
      abort() { this.aborted = true; if (this.handler) this.handler(); }
    };
  }
  function throws(f, code, name) {
    try { f(); } catch (e) {
      check(e.code === code && e.message.includes(name), String(e) + ' / ' + e.code);
      return;
    }
    throw Error('expected ' + code);
  }
  async function rejection(p) {
    try { await p; } catch (e) { return e; }
    throw Error('expected rejection');
  }
  check(await m.offThread(), 'first poll on JS');
  const shared = m.shared();
  check(shared === m.shared() && shared === m.echo(shared) && shared.value === 42, 'identity');
  check(m.group({bundles:[{entries:[shared]}]}).bundles[0].entries[0] === shared, 'nested record');
  check(m.bundle({entries:[shared,null]}).entries[0] === shared &&
        m.choice({type:'found',item:shared}).item === shared, 'nested objects');
  check(await expo.modules.Manual.ready(41) === 42, 'manual');
  const o = m.item(5);
  const later = o.later('item');
  check(m.read(o) === 5 && o.add(4) === 9, 'methods');
  // Rexc defines Symbol.dispose when the engine lacks it, as `using` lowered by Babel or Bun expects.
  check(typeof Symbol.dispose === 'symbol' && typeof o[Symbol.dispose] === 'function', 'Symbol.dispose');
  o[Symbol.dispose](); o.dispose();
  throws(() => o.add(2), 'ERR_REXC_DISPOSED', 'Item');
  throws(() => o.value, 'ERR_REXC_DISPOSED', 'Item');
  throws(() => m.read(o), 'ERR_REXC_DISPOSED', 'Item');
  check((await rejection(o.later('x'))).code === 'ERR_REXC_DISPOSED', 'disposed async');
  check(await later === 'item5', 'receiver owned by task');
  throws(() => m.read({}), 'ERR_REXC_ARGUMENT', 'Item');
  throws(() => m.send({},1), 'ERR_REXC_ARGUMENT', 'Observe');
  throws(() => m.emit(()=>{},()=>{}), 'ERR_REXC_ARGUMENT', 'Events');
  m.__rexcExpect({Item:['missing']});
  throws(() => shared.missing, 'ERR_REXC_DRIFT', 'Item.missing');
  const order = [];
  const actions = {
    started(s, progress, bytes) { check(this === actions && progress.done === 1 && bytes[1] === 6, 'receiver or borrowed snapshot'); order.push(s); throw Error('listener sentinel'); },
    stopped(n) { order.push(n); }
  };
  m.emit(n => {
    order.push(n);
    if (n === 1) m.send(n => order.push(n), 4);
  }, actions);
  check(!order.length, 'must enqueue');
  await new Promise(done => m.send(() => m.send(done, 6),5));
  check(order.join() === '1,start,2,3,4' && reports() === 1, 'FIFO / uncaught ' + order);
  check(held() === 0, 'dropped listeners still held');
  const normal = signal();
  const answer = await m.answer(shared, n => order.push(n), {signal:normal});
  check(answer === 43 && order.pop() === 42 && !normal.handler, 'settle order');
  check((await rejection(m.answer(m.item(0),()=>{}))).code === 'ERR_DENIED', 'async error');
  check((await rejection(m.answer(null,()=>{}))).code === 'ERR_REXC_ARGUMENT', 'async arguments');
  if (generation === 0) {
    check((await rejection(m.fail())).code === 'ERR_REXC_PANIC', 'async panic');
    m.item(9999).dispose();
  }
  const before = signal();
  before.abort();
  check((await rejection(shared.wait(()=>{throw Error('started')},{signal:before}))).name === 'AbortError','already aborted');
  const during = signal({message:'cancel'});
  let pending;
  await new Promise(started => { pending = shared.wait(started,{signal:during}); });
  during.abort();
  check((await rejection(pending)) === during.reason && !during.handler, 'abort reason');
  globalThis.keep = [shared,o];
  for(let i=0;i<50;i++) m.item(i);
  collect();
  // Allow an engine with asynchronous native finalizers to finish collection.
  const limit = now() + 2e9;
  while (m.live() > 1 && now() < limit) await expo.modules.Manual.ready(0);
  check(m.live() === 1, 'GC retained objects');
  const end = globalThis.end = signal();
  await new Promise(started => { shared.wait(started,{signal:end}); });
  const seen = [0,0];
  await new Promise(resolve => {
    globalThis.subscription = m.subscribe(n => {
      if ((n >> 1) !== generation) throw Error('stale runtime');
      seen[n & 1]++;
      if (seen[0] && seen[1]) resolve();
    }, generation);
  });
  throws(() => m.read(subscription), 'ERR_REXC_ARGUMENT', 'Item');
  check(m.pending() >= 1 && end.handler && reports() === 1, 'pending on close');
  m.send(() => { throw Error('queued during close'); }, 7);
})().then(() => finish(false), e => { log(String(e) + '\n' + e.stack); finish(true); });
