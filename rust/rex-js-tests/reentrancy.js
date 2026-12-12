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
})().then(() => finish(false), e => { log(String(e) + '\n' + e.stack); finish(true); });
