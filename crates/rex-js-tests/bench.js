(function () {
  const m = expo.modules.Bench;
  const short = "a".repeat(20);
  const long = "a".repeat(2000);
  const unicode = "é日💡".repeat(5);
  const row = { x: 9, active: true, name: "river", rank: -7, amount: 2.5, detail: { score: 3, note: "brook" } };
  const rows = Array.from({length: 100}, (_, i) => Object.assign({}, row, {x: i}));
  const numbers = Array.from({length: 1000}, (_, i) => i * 0.5);
  const state = { type: "running", done: 3, total: 10 };
  const options = { name: "river", active: false };
  const echoed = m.rows(rows);
  const result = m.options(options);
  if (m.add(2, 3) !== 5 || m.noop() !== undefined || m.sum(numbers) !== 249750 ||
      m.greet(short) !== short + "!" || m.greet(long) !== long + "!" || m.greet(unicode) !== unicode + "!" ||
      JSON.stringify(m.echo(row)) !== JSON.stringify(row) || JSON.stringify(echoed) !== JSON.stringify(rows) ||
      m.state(state).done !== 3 || result.rank != null || result.name !== "river" || result.active !== false ||
      m.increment() !== 1) throw Error("Incorrect benchmark results");

  const cases = [
    ["add", 8000, i => m.add(i, 0.5)],
    ["noop", 8000, () => { m.noop(); return 1; }],
    ["ascii20", 3500, () => m.greet(short).length],
    ["ascii2000", 1300, () => m.greet(long).length],
    ["unicode", 2500, () => m.greet(unicode).length],
    ["echo", 1400, () => m.echo(row).detail.score],
    ["sum1000", 240, () => m.sum(numbers)],
    ["rows100", 20, () => m.rows(rows)[99].x],
    ["union", 1400, () => m.state(state).done],
    ["options", 1400, () => m.options(options).name.length],
    ["counter", 8000, () => m.increment()],
  ];
  const samples = cases.map(() => []);
  let checksum = 0;
  for (let round = -4; round < 31; ++round) {
    for (let j = 0; j < cases.length; ++j) {
      const index = (j + round + 4) % cases.length;
      const n = cases[index][1], fn = cases[index][2];
      const start = now();
      let total = 0;
      for (let i = 0; i < n; ++i) total += fn(i);
      const elapsed = now() - start;
      checksum += total;
      if (round >= 0) samples[index].push(elapsed / n);
    }
  }
  const medians = {};
  cases.forEach((c, i) => { medians[c[0]] = samples[i].sort((a, b) => a - b)[15]; });
  log(JSON.stringify({medians, checksum}));
})();
