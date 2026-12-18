// The `cfg(…)` keys of Cargo's `[target.'cfg(…)'.dependencies]` tables: parsed, combined along a dependency path,
// judged for each Rexc platform, and written back into the link crate. No npm package parses Cargo's cfg grammar (the
// `cfg-expr` crate is Rust's), and the grammar is small: `name`, `name = "value"`, `all(…)`, `any(…)`, `not(…)`.
import type { LinkedPlatform } from "./crate.ts";

export type Cfg =
  | { kind: "option"; name: string; value?: string }
  | { kind: "all" | "any"; of: Cfg[] }
  | { kind: "not"; of: Cfg };

/**
 * The predicate of a `[target.<key>]` table, or undefined when the key is not a `cfg(…)` Rexc can read, such as a
 * target triple: such a table's dependencies are then linked on every target, as Cargo builds them on some.
 */
export function targetCfg(key: string): Cfg | undefined {
  const tokens = key.match(/"(?:[^"\\]|\\.)*"|[A-Za-z_][A-Za-z0-9_]*|[(),=]|\S/g) ?? [];
  let at = 0;
  const take = (expected?: string): string => {
    const token = tokens[at++];
    if (token === undefined || (expected !== undefined && token !== expected)) throw new SyntaxError(key);
    return token;
  };
  const list = (): Cfg[] => {
    take("(");
    const of: Cfg[] = [];
    while (tokens[at] !== ")") {
      of.push(predicate());
      if (tokens[at] === ",") at++;
      else break;
    }
    take(")");
    return of;
  };
  const predicate = (): Cfg => {
    const name = take();
    if (!/^[A-Za-z_]/.test(name)) throw new SyntaxError(key);
    if ((name === "all" || name === "any") && tokens[at] === "(") return { kind: name, of: list() };
    if (name === "not" && tokens[at] === "(") {
      const [of, ...rest] = list();
      if (of === undefined || rest.length > 0) throw new SyntaxError(key);
      return { kind: "not", of };
    }
    if (tokens[at] !== "=") return { kind: "option", name };
    at++;
    const value = take();
    if (!value.startsWith('"')) throw new SyntaxError(key);
    return { kind: "option", name, value: JSON.parse(value) as string };
  };
  try {
    take("cfg");
    const [cfg, ...rest] = list();
    return cfg !== undefined && rest.length === 0 && at === tokens.length ? cfg : undefined;
  } catch {
    return undefined;
  }
}

/** `cfg` as Cargo and `#[cfg(…)]` write it, without the outer `cfg(…)`. */
export function formatCfg(cfg: Cfg): string {
  switch (cfg.kind) {
    case "option":
      return cfg.value === undefined ? cfg.name : `${cfg.name} = ${JSON.stringify(cfg.value)}`;
    case "not":
      return `not(${formatCfg(cfg.of)})`;
    default:
      return `${cfg.kind}(${cfg.of.map(formatCfg).join(", ")})`;
  }
}

/** Both conditions, where undefined is "always". */
export function bothCfg(a: Cfg | undefined, b: Cfg | undefined): Cfg | undefined {
  if (a === undefined) return b;
  if (b === undefined) return a;
  return joined("all", a, b);
}

/** Either condition, where undefined is "always". */
export function eitherCfg(a: Cfg | undefined, b: Cfg | undefined): Cfg | undefined {
  if (a === undefined || b === undefined) return undefined;
  return joined("any", a, b);
}

function joined(kind: "all" | "any", a: Cfg, b: Cfg): Cfg {
  const parts = [a, b].flatMap((cfg) => (cfg.kind === kind ? cfg.of : [cfg]));
  const unique = [...new Map(parts.map((cfg) => [formatCfg(cfg), cfg])).values()];
  return unique.length === 1 ? unique[0]! : { kind, of: unique };
}

/**
 * What every target of a Rexc platform has, as the link crate's cfgs see it: Android devices and the Linux build
 * machine (Rexc's Android backend is every target that is not Apple or wasm), Apple's operating systems, and
 * `wasm32-unknown-unknown`. A value listed with others is true on some targets and false on the rest.
 */
const PLATFORM_CFGS: Record<LinkedPlatform, Record<string, readonly string[] | boolean>> = {
  android: {
    target_os: ["android", "linux"],
    target_family: ["unix"],
    target_vendor: ["unknown"],
    target_arch: ["aarch64", "arm", "x86", "x86_64"],
    unix: true,
    windows: false,
  },
  apple: {
    target_os: ["ios", "macos", "tvos", "visionos", "watchos"],
    target_family: ["unix"],
    target_vendor: ["apple"],
    target_arch: ["aarch64", "x86_64"],
    unix: true,
    windows: false,
  },
  web: {
    target_os: ["unknown"],
    target_family: ["wasm"],
    target_vendor: ["unknown"],
    target_arch: ["wasm32"],
    unix: false,
    windows: false,
  },
};

/** Whether some target of `platform` may build what `cfg` guards (undefined: always). Only a cfg false on every
 * one of its targets rules a platform out; a predicate Rexc does not know, such as `feature = "…"`, never does. */
export function cfgMayHold(cfg: Cfg | undefined, platform: LinkedPlatform): boolean {
  return cfg === undefined || evaluate(cfg, PLATFORM_CFGS[platform]) !== false;
}

/** true, false, or undefined when it holds on some targets and not others or Rexc cannot tell. */
function evaluate(cfg: Cfg, known: Record<string, readonly string[] | boolean>): boolean | undefined {
  switch (cfg.kind) {
    case "option": {
      const fact = known[cfg.name];
      if (cfg.value === undefined) return typeof fact === "boolean" ? fact : undefined;
      if (!Array.isArray(fact)) return undefined;
      if (!fact.includes(cfg.value)) return false;
      return fact.length === 1 ? true : undefined;
    }
    case "not": {
      const value = evaluate(cfg.of, known);
      return value === undefined ? undefined : !value;
    }
    case "all": {
      const values = cfg.of.map((of) => evaluate(of, known));
      return values.includes(false) ? false : values.every((v) => v === true) ? true : undefined;
    }
    case "any": {
      const values = cfg.of.map((of) => evaluate(of, known));
      return values.includes(true) ? true : values.every((v) => v === false) ? false : undefined;
    }
  }
}
