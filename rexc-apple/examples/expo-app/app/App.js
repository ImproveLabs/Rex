// The JavaScript driver of the Rexc spike. It runs at launch (pass 1), reloads the app, and runs
// again (pass 2), printing `REXC PASS`/`REXC FAIL` lines that expo-app.mjs asserts on.
import { requireNativeModule } from 'expo';
import { useEffect } from 'react';
import { Text, View } from 'react-native';

const H = requireNativeModule('RexcSpikeHarness');
const MODULES = ['Spike', 'SpikeLegacy'];
let failures = 0;

function log(line) {
  H.log(line);
}

function check(name, ok, detail = '') {
  if (!ok) failures += 1;
  log(`REXC ${ok ? 'PASS' : 'FAIL'} ${name}${detail ? ` (${detail})` : ''}`);
}

const tick = () => new Promise((resolve) => setTimeout(resolve, 30));
const value = (m, key) => (typeof m[key] === 'function' ? m[key]() : m[key]);
const median = (xs) => [...xs].sort((a, b) => a - b)[Math.floor(xs.length / 2)];

async function listenerOrders(name, M) {
  const orders = [
    ['js', 'rust', 'js', 'rust'],
    ['js', 'rust', 'rust', 'js'],
    ['rust', 'js', 'js', 'rust'],
    ['rust', 'js', 'rust', 'js'],
  ];
  for (const order of orders) {
    M.clearHooks();
    let sub = null;
    const seen = [];
    for (let i = 0; i < 4; i++) {
      const host = order[i];
      const on = i < 2;
      if (host === 'js') {
        if (on) sub = M.addListener('pinged', () => {});
        else sub.remove();
      } else if (on) H.rustSubscribe(name, 'pinged');
      else H.rustUnsubscribe(name, 'pinged');
      await tick();
      seen.push(value(M, 'hooks').join('+'));
    }
    const expected = ['start:pinged', 'start:pinged', 'start:pinged', 'start:pinged+stop:pinged'];
    // A Module subclass's OnStartObserving/OnStopObserving definitions follow the same count.
    if (M.definitionHooks !== undefined) seen.push('definitions ' + value(M, 'definitionHooks').join('+'));
    if (M.definitionHooks !== undefined) expected.push('definitions start:pinged+stop:pinged');
    check(
      `${name} listener count ${order[0]} starts, ${order[2]} stops first`,
      JSON.stringify(seen) === JSON.stringify(expected),
      seen.join(' | ')
    );
  }
}

function benchmark(name, M) {
  const point = { x: 1.5, y: -2, label: 'bench', tags: ['a', 'b'] };
  const members = {
    add: [200000, () => M.add(1, 2)],
    noop: [200000, () => M.noop()],
    echo: [100000, () => M.echo('hello, rexc')],
    roundTrip: [50000, () => M.roundTrip(point)],
  };
  for (const [member, [iterations, call]] of Object.entries(members)) {
    const hermes = [];
    const rust = [];
    for (let run = 0; run < 5; run++) {
      const start = performance.now();
      for (let i = 0; i < iterations; i++) call();
      hermes.push(((performance.now() - start) * 1e6) / iterations);
      rust.push(H.rustBench(name, member, iterations));
    }
    log(`REXC BENCH ${name}.${member} hermes=${median(hermes).toFixed(1)}ns rust=${median(rust).toFixed(1)}ns (median of 5, ${iterations} calls each)`);
  }
}

async function run(pass, name) {
  const M = requireNativeModule(name);
  const early = H.early();
  const id = value(M, 'instanceId');
  check(`${name} one instance from Hermes and Rust`, id === H.rust(name, 'instanceId'), id);
  check(`${name} created by Rexc before the runtime`, early.includes(`${name}{instance=${id} creations=1`), early);
  check(`${name} created once`, value(M, 'creations') === 1 && H.rust(name, 'creations') === '1');
  check(`${name} calls from Hermes`, M.add(40, 2) === 42 && M.echo('hi') === 'hi');
  const point = M.roundTrip({ x: 1.5, y: -2, label: 'js', tags: ['a'] });
  check(`${name} record from Hermes`, point.x === 1.5 && point.label === 'js' && point.tags[0] === 'a', JSON.stringify(point));
  check(`${name} calls from Rust`, H.rust(name, 'add') === '42' && H.rust(name, 'echo') === 'from rust', H.rust(name, 'roundTrip'));
  if (name === 'SpikeLegacy') check('SpikeLegacy definition() function', M.legacyHello() === 'hello from the definition');
  check(`${name} @JS members`, M.describe({}) === 'a JavaScript value' && M.appContextId() !== 'none', M.appContextId());

  const received = [];
  const sub = M.addListener('pinged', (p) => received.push(p.label));
  H.rustSubscribe(name, 'pinged');
  const before = H.rustReceived(name, 'pinged');
  M.ping('from js');
  H.rust(name, 'ping');
  await tick();
  const inRust = H.rustReceived(name, 'pinged') - before;
  check(`${name} events reach both hosts`, inRust === 2 && received.join(',') === 'from js,from rust', `rust=${inRust} js=${received.join(',')}`);
  sub.remove();
  H.rustUnsubscribe(name, 'pinged');
  await tick();

  await listenerOrders(name, M);

  const context = M.appContextId();
  if (pass === 1) {
    H.remember(`${name}.instance`, id);
    H.remember(`${name}.context`, context);
  } else {
    check(`${name} same instance after the reload`, H.recall(`${name}.instance`) === id, `${H.recall(`${name}.instance`)} -> ${id}`);
    check(`${name} attached to the new app context`, H.recall(`${name}.context`) !== context && context === H.appContextId(), `${H.recall(`${name}.context`)} -> ${context}`);
  }
  if (pass === 1) benchmark(name, M);
}

function testRustModules() {
  const names = Object.keys(globalThis.expo?.modules ?? {});
  check('RustCounter enumerated in expo.modules', names.includes('RustCounter'), names.join(','));
  const RC = globalThis.expo?.modules?.RustCounter;
  const required = requireNativeModule('RustCounter');
  check('RustCounter exposed on expo.modules and cached', RC === required && typeof RC?.nextValue === 'function');
  check('RustCounter.nextValue works from Hermes', RC.nextValue(41) === 42 && RC.nextValue(10, 5) === 15);
  let overflowCode = null;
  try {
    RC.nextValue(0x7fffffff, 1);
  } catch (error) {
    overflowCode = error?.code ?? null;
  }
  check('RustCounter overflow throws ERR_COUNTER_OVERFLOW', overflowCode === 'ERR_COUNTER_OVERFLOW', String(overflowCode));
  let argCode = null;
  try {
    RC.nextValue('bad');
  } catch (error) {
    argCode = error?.code ?? null;
  }
  check('RustCounter invalid arg throws ERR_REXC_ARGUMENT', argCode === 'ERR_REXC_ARGUMENT', String(argCode));
}

async function main() {
  const pass = H.pass();
  log(`REXC pass ${pass} appContext=${H.appContextId()}`);
  check('Unbound (no Rust binding) from Hermes', requireNativeModule('Unbound').triple(5) === 15);
  try {
    testRustModules();
  } catch (error) {
    check('RustCounter threw', false, String(error && error.stack ? error.stack : error));
  }
  for (const name of MODULES) {
    try {
      await run(pass, name);
    } catch (error) {
      check(`${name} threw`, false, String(error && error.stack ? error.stack : error));
    }
  }
  log(`REXC pass ${pass} done, ${failures} failed`);
  if (pass === 1 && failures === 0) {
    H.reload();
  } else {
    H.finish(failures === 0 ? 0 : 1);
  }
}

export default function App() {
  useEffect(() => {
    main();
  }, []);
  return (
    <View style={{ flex: 1, alignItems: 'center', justifyContent: 'center' }}>
      <Text>Rexc spike</Text>
    </View>
  );
}
