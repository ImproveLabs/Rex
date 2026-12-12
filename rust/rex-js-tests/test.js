(function () {
  const m = expo.modules.Manual;
  if (m.add(1, 2) !== 3 || m.add.length !== 2) throw Error("manual descriptor");
  let error;
  try { m.add("bad", 1); } catch (e) { error = e; }
  if (!error || error.code !== "ERR_REX_ARGUMENT") throw Error("argument error");
  log("Hermes bridge tests passed");
})();
