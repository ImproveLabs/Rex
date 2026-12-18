import { resolve } from "node:path";
import type { AppConfig } from "./config.ts";
import type { ResolvedCrate } from "./crate.ts";
import type { Resolution } from "./resolve.ts";

export type LinkOwnership = "rexc" | "app";

/** The generated link crate's Cargo `[lib] name` (rlib when the app owns the cdylib). */
export const APP_LINK_RLIB = "rexc_autolink";

export interface ShippedLibrary {
  ownership: LinkOwnership;
  /** The `System.loadLibrary` / `-l` name. */
  library: string;
  /** Directory of the crate that is built into that native library. */
  dir: string;
  ownerCrate?: ResolvedCrate;
}

export function linkOwnership(config: AppConfig): LinkOwnership {
  return config.link.owner ? "app" : "rexc";
}

export function shippedLibrary(resolution: Resolution): ShippedLibrary {
  const { config, projectRoot, ownerCrate } = resolution;
  if (ownerCrate) {
    return { ownership: "app", library: ownerCrate.lib, dir: ownerCrate.dir, ownerCrate };
  }
  return {
    ownership: "rexc",
    library: config.link.library,
    dir: resolve(projectRoot, config.link.dir),
  };
}