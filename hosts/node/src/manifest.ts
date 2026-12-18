/** The manifest written by rexc-codegen at generated/rexc.json. */
export interface Manifest {
  generated: string;
  package: string;
  modules: ManifestModule[];
  types: ManifestType[];
}

export interface ManifestModule {
  name: string;
  javascriptName: string;
  swift: string | null;
  platforms: string[];
  rs: boolean;
  js: boolean;
  members: ManifestMember[];
}

interface SwiftParameter {
  name: string;
  swiftType: string;
}

interface ManifestMember {
  javascriptName: string;
  kind: "function" | "property" | "event" | "installed";
  async: boolean;
  platforms: string[];
  rs: boolean;
  js: boolean;
  fingerprint: string;
  setter?: { fingerprint: string };
}

export interface AppleMember extends ManifestMember {
  parameters: SwiftParameter[];
  swiftReturnType: string;
}

type ManifestType = { name: string } & (
  | { kind: "record"; fields: SwiftParameter[] }
  | { kind: "enum"; values: string[] }
  | { kind: "union" }
);

// The kind numbers are REXC_MEMBER_* in rexc_apple.h.
export type MemberFingerprint = readonly [name: string, kind: string, fingerprint: string];

export interface ModuleContract {
  name: string;
  fingerprints: readonly MemberFingerprint[];
}

export function readManifest(document: unknown): Manifest {
  const manifest = document as Partial<Manifest> | null;
  if (!manifest || typeof manifest.generated !== "string" || typeof manifest.package !== "string"
      || !Array.isArray(manifest.modules) || !Array.isArray(manifest.types)) {
    throw new Error("Expected a Rexc manifest from rexc-codegen (generated/rexc.json)");
  }
  return manifest as Manifest;
}

export function nodeModules(manifest: Manifest): (ManifestModule & { swift: string })[] {
  return manifest.modules.filter(
    (module): module is ManifestModule & { swift: string } => module.swift !== null && !module.rs && !module.js,
  );
}

export function appleMembers(module: ManifestModule): AppleMember[] {
  return module.members.filter((member): member is AppleMember => member.platforms.includes("apple"));
}

export function moduleContract(module: ManifestModule): ModuleContract {
  const fingerprints: MemberFingerprint[] = [];
  for (const member of appleMembers(module)) {
    const kind = { function: "0", property: "1", event: "3", installed: "0" }[member.kind];
    fingerprints.push([member.javascriptName, kind, member.fingerprint]);
    if (member.setter) fingerprints.push([`set:${member.javascriptName}`, "2", member.setter.fingerprint]);
  }
  return { name: module.javascriptName, fingerprints };
}
