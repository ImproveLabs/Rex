declare const expo: {
  modules: Record<string, any>;
};

const native = expo.modules["RustCounter"];
// Simulate generated JS with a stale fingerprint missing `renamedMember`, while existing `nextValue` keeps working.
const drifted: any =
  native?.__rexcFingerprint === "0000000000000000"
    ? native
    : Object.fromEntries(
        ["nextValue", "renamedMember"].map((member) => {
          const entry = native && Object.prototype.hasOwnProperty.call(native, member) ? native[member] : undefined;
          const missing = () => {
            throw Object.assign(
              new Error(`Rust module RustCounter.${member} is missing from the installed app. Rebuild the app.`),
              { code: "ERR_REXC_DRIFT" }
            );
          };
          return [member, typeof entry === "function" ? entry.bind(native) : missing];
        })
      );

if (drifted.nextValue(5) !== 6) {
  throw new Error("Present member must keep working across drift");
}

let driftCode: string | null = null;
try {
  drifted.renamedMember();
} catch (error: any) {
  driftCode = error?.code ?? null;
}
if (driftCode !== "ERR_REXC_DRIFT") {
  throw new Error(`Expected ERR_REXC_DRIFT, got ${driftCode}`);
}
