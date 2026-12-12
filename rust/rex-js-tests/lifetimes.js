(async function () {
  const m = expo.modules.Throughput;
  const counter = m.counter();
  const samples = {object:[],ready:[],listener:[]};
  async function ready(n) {
    let total=0;
    for(let i=0;i<n;i++) total+=await m.ready(i);
    return total;
  }
  for(let r=-4;r<31;r++) {
    let last=0, t=now();
    for(let i=0;i<8000;i++) last=counter.increment();
    let elapsed=now()-t;
    if(last!==(r+5)*8000) throw Error('bad counter');
    if(r>=0) samples.object.push(elapsed/8000);
    t=now();
    const sum=await ready(384);
    elapsed=now()-t;
    if(sum!==73920) throw Error('bad ready');
    if(r>=0) samples.ready.push(elapsed/384);
  }
  for(let r=-2;r<21;r++) {
    const t=now();
    await new Promise((resolve,reject) => {
      let seen=0;
      function accept(v) {
        if(v.x!==seen || !v.active || v.rank!==7 || v.name!=='river' || v.amount!==2 ||
           v.detail.score!==3 || v.detail.note!=='brook') reject(Error('bad delivery'));
        if(++seen===10000) resolve();
      }
      m.startListener(accept,10000);
    });
    if(r>=0) samples.listener.push((now()-t)/10000);
  }
  const medians={};
  for(const name of Object.keys(samples)) {
    const list=samples[name].sort((a,b)=>a-b);
    medians[name]=list[list.length>>1];
  }
  log(JSON.stringify({medians}));
})().then(() => finish(false), e => { log(String(e) + '\n' + e.stack); finish(true); });
