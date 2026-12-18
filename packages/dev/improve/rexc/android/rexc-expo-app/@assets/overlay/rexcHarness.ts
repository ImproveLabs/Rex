import { PlainSpike, RexcSpike, type Subscription } from './modules/rexc-spike';

// One id per JavaScript runtime: commands name the runtime they are for ('*' for all).
const id = Math.random().toString(36).slice(2, 8);
const report = (key: string, value: unknown) =>
  RexcSpike.report(`${id}:${key}`, typeof value === 'string' ? value : JSON.stringify(value));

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
    'hermes->kotlin add(Int,Int)': timeNs(iterations, (i) => { sink += RexcSpike.add(i, 1); }),
    'hermes->kotlin constructionCount (property get)': timeNs(iterations, () => { sink += RexcSpike.constructionCount; }),
    'hermes->kotlin greet(String)': timeNs(iterations, () => { sink += RexcSpike.greet('Rexc').length; }),
    'hermes->kotlin centroid(List<Point>)': timeNs(iterations, () => { sink += RexcSpike.centroid(points).x; }),
    'floor: hermes js function call': timeNs(iterations, (i) => { sink += noop(i); }),
  };
  return { sink, result };
}

function handle(name: string, arg: string) {
  switch (name) {
    case 'state':
      report('state', {
        note: RexcSpike.note,
        constructions: RexcSpike.constructionCount,
        identity: RexcSpike.identity(),
        environment: RexcSpike.environment(),
        add: RexcSpike.add(2, 3),
        greet: RexcSpike.greet('js'),
        centroid: RexcSpike.centroid([{ x: 0, y: 0 }, { x: 2, y: 4 }]),
        plain: PlainSpike.describe(),
        jsOnly: typeof RexcSpike.report,
      });
      break;
    case 'setNote':
      RexcSpike.note = arg;
      report('setNote', RexcSpike.note);
      break;
    case 'subPing':
      pingSubscription?.remove();
      pingSubscription = RexcSpike.addListener('ping', (ping) => pings.push(`${ping.count}:${ping.source}`));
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
      pulseSubscription = RexcSpike.addListener('pulse', () => {});
      report('subPulse', RexcSpike.pulseObservers());
      break;
    case 'unsubPulse':
      pulseSubscription?.remove();
      pulseSubscription = null;
      report('unsubPulse', RexcSpike.pulseObservers());
      break;
    case 'emitPing':
      RexcSpike.emitPing(Number(arg), `js-${id}`);
      report('emitPing', 'ok');
      break;
    case 'apply':
      report('apply', String(RexcSpike.apply(Number(arg), (value) => value + 1)));
      break;
    case 'bench':
      report('bench', bench(Number(arg) || 200_000).result);
      break;
    default:
      report(name, `unknown command ${name}`);
  }
}

RexcSpike.addListener('command', (command) => {
  const [target, name, arg = ''] = command.split('|');
  if (target !== id && target !== '*') return;
  try {
    handle(name, arg);
  } catch (error) {
    report(name, `error: ${String(error)}`);
  }
});

RexcSpike.report('ready', id);
