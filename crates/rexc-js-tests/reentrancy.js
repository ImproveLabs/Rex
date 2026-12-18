(async function () {
  const m = expo.modules.Life;
  const ready = expo.modules.Manual.ready;
  function check(condition, message) {
    if (!condition) throw Error(message);
  }
  const NativePromise = globalThis.Promise;
  let saved;
  let calls = 0;
  globalThis.Promise = function (executor) {
    return new NativePromise((resolve, reject) => {
      if (!saved) saved = executor;
      executor(resolve, reject);
      if (++calls === 2) {
        try { saved(value => { calls += 100; resolve(value); }, reject); } catch {}
      }
    });
  };
  check(await ready(41) === 42, 'first promise');
  const second = ready(8);
  check(await second === 9, 'second promise');
  check(calls === 2, "a retained executor replaced another promise resolver");
  globalThis.Promise = NativePromise;

  const failure = await expo.modules.Check.checkLater().catch(error => error);
  check(failure instanceof Error && failure.code === 'ERR_FAILED' &&
        failure.message === 'Try again' && failure.retryAfterMs === 50,
        'async declared error lost its fields');

  let reasonReads = 0, handler, pending;
  const signal = {
    aborted: false,
    addEventListener(_, fn) { handler = fn; },
    removeEventListener() { handler = null; },
    get reason() {
      if (++reasonReads === 1) {
        handler();
        return 'outer reason';
      }
      return 'nested reason';
    }
  };
  const object = m.item(5);
  await new Promise(started => { pending = object.wait(started, {signal}); });
  handler();
  const reason = await pending.catch(e => e);
  check(reason === 'outer reason' && reasonReads === 1 && !handler,
        'abort read reason reentrantly: ' + reason);

  const define = Object.defineProperty;
  Object.defineProperty = function (target, name, descriptor) {
    check(name !== '', 'reentrant drift registration used an invalidated member name');
    const result = define(target, name, descriptor);
    if (name === 'firstMissing') {
      m.__rexcExpect({Item: Array.from({length: 100}, (_, i) => 'otherMissing' + i)});
    }
    return result;
  };
  try { m.__rexcExpect({Item: ['firstMissing', 'secondMissing']}); }
  finally { Object.defineProperty = define; }
  for (const name of ['firstMissing', 'secondMissing', 'otherMissing99']) {
    try { object[name]; }
    catch (e) {
      check(e.code === 'ERR_REXC_DRIFT' && e.message.includes(name), 'wrong drift error');
      continue;
    }
    throw Error('missing drift error for ' + name);
  }
})().then(() => finish(false), e => { log(String(e) + '\n' + e.stack); finish(true); });
