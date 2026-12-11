import { PlainSpike, RexSpike, type Subscription } from './modules/rex-spike';

// One id per JavaScript runtime: commands name the runtime they are for ('*' for all).
const id = Math.random().toString(36).slice(2, 8);
const report = (key: string, value: unknown) =>
  RexSpike.report(`${id}:${key}`, typeof value === 'string' ? value : JSON.stringify(value));

const pings: string[] = [];
let pingSubscription: Subscription | null = null;
let pulseSubscription: Subscription | null = null;

function timeNs(iterations: number, body: (i: number) => void): number[] {
  for (let i = 0; i < 20_000; i++) body(i);
  const rounds: number[] = [];
  for (let r = 0; r < 7; r++) {
    const start = performance.now();
    for (let i = 0; i < iterations; i++) body(i);
    rounds.push(((performance.now() - start) * 1e6) / iterations);
  }
  return rounds;
}

function bench(iterations: number) {
  const points = [{ x: 1, y: 2 }, { x: 3, y: 4 }];
  let sink = 0;
  const noop = (i: number) => i + 1;
  const result = {
    'hermes->kotlin add(Int,Int)': timeNs(iterations, (i) => { sink += RexSpike.add(i, 1); }),
    'hermes->kotlin constructionCount (property get)': timeNs(iterations, () => { sink += RexSpike.constructionCount; }),
    'hermes->kotlin greet(String)': timeNs(iterations, () => { sink += RexSpike.greet('Rex').length; }),
    'hermes->kotlin centroid(List<Point>)': timeNs(iterations, () => { sink += RexSpike.centroid(points).x; }),
    'floor: hermes js function call': timeNs(iterations, (i) => { sink += noop(i); }),
  };
  return { sink, result };
}

function handle(name: string, arg: string) {
  switch (name) {
    case 'state':
      report('state', {
        note: RexSpike.note,
        constructions: RexSpike.constructionCount,
        identity: RexSpike.identity(),
        environment: RexSpike.environment(),
        add: RexSpike.add(2, 3),
        greet: RexSpike.greet('js'),
        centroid: RexSpike.centroid([{ x: 0, y: 0 }, { x: 2, y: 4 }]),
        plain: PlainSpike.describe(),
        jsOnly: typeof RexSpike.report,
      });
      break;
    case 'setNote':
      RexSpike.note = arg;
      report('setNote', RexSpike.note);
      break;
    case 'subPing':
      pingSubscription?.remove();
      pingSubscription = RexSpike.addListener('ping', (ping) => pings.push(`${ping.count}:${ping.source}`));
      report('subPing', 'ok');
      break;
    case 'unsubPing':
      pingSubscription?.remove();
      pingSubscription = null;
      report('unsubPing', 'ok');
      break;
    case 'pings':
      report('pings', pings.join(','));
      break;
    case 'subPulse':
      pulseSubscription = RexSpike.addListener('pulse', () => {});
      report('subPulse', RexSpike.pulseObservers());
      break;
    case 'unsubPulse':
      pulseSubscription?.remove();
      pulseSubscription = null;
      report('unsubPulse', RexSpike.pulseObservers());
      break;
    case 'emitPing':
      RexSpike.emitPing(Number(arg), `js-${id}`);
      report('emitPing', 'ok');
      break;
    case 'apply':
      report('apply', String(RexSpike.apply(Number(arg), (value) => value + 1)));
      break;
    case 'bench':
      report('bench', bench(Number(arg) || 200_000).result);
      break;
    default:
      report(name, `unknown command ${name}`);
  }
}

RexSpike.addListener('command', (command) => {
  const [target, name, arg = ''] = command.split('|');
  if (target !== id && target !== '*') return;
  try {
    handle(name, arg);
  } catch (error) {
    report(name, `error: ${String(error)}`);
  }
});

RexSpike.report('ready', id);
