// Keep the linked checkout usable from source. Publish dist/ so Node never has to
// strip types inside node_modules.
import { chmodSync, copyFileSync, writeFileSync } from "node:fs";
import pkg from "../package.json" with { type: "json" };

const { private: sourceOnly, scripts, devDependencies, files, ...metadata } = pkg;
const compiled = (paths: Record<string, string>) =>
  Object.fromEntries(Object.entries(paths).map(([key, path]) => [key, path.replace(/\.ts$/, ".js")]));

const bin = compiled(pkg.bin);
for (const path of Object.values(bin)) chmodSync(`dist/${path}`, 0o755);
for (const file of ["README.md", "LICENSE"]) copyFileSync(file, `dist/${file}`);
writeFileSync("dist/package.json", JSON.stringify({
  ...metadata,
  exports: compiled(pkg.exports),
  bin,
  files: ["src", "bin"],
}, null, 2) + "\n");
