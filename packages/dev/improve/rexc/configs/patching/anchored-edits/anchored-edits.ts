/**
 * The edit engine Rexc's codemods share: exact text replacements, each kept inside one declaration that is selected by
 * its syntax kind and by how it starts or what it contains, so it touches nothing else, and fails, naming the file and
 * the anchor, when upstream's text drifts. Runs in the `codemod jssg run` sandbox, so it imports only types.
 */
import type { Transform, TypesMap } from "@codemod.com/jssg-types/main";

export interface Replacement {
  from: string;
  to: string;
  /** How many times `from` occurs; each is replaced. Default 1. */
  count?: number;
}

/** Replacements inside one declaration: the one node of `kind` whose text starts with `startsWith` and includes `includes`. */
export interface DeclarationEdit {
  kind: string;
  startsWith?: string;
  includes?: string;
  replacements: readonly Replacement[];
  /** Text added after the declaration. */
  after?: string;
}

/** Replacements in the whole file, for text outside any declaration (imports, includes) or in files with no grammar. */
export interface FileEdit {
  kind?: undefined;
  replacements: readonly Replacement[];
}

export type AnchoredEdit = DeclarationEdit | FileEdit;

/** Edits by the path of the file in the upstream repository. */
export type AnchoredEdits = Readonly<Record<string, readonly AnchoredEdit[]>>;

function occurrences(text: string, needle: string): number {
  let count = 0;
  for (let at = text.indexOf(needle); at !== -1; at = text.indexOf(needle, at + needle.length))
    count++;
  return count;
}

function quote(text: string): string {
  return JSON.stringify(text.length > 100 ? `${text.slice(0, 100)}...` : text);
}

/** Whether `text` already has an edit's result: every `to` (and its `after`). */
function applied(text: string, edit: AnchoredEdit): boolean {
  return (
    edit.replacements.every(({ to }) => text.includes(to)) &&
    (edit.kind === undefined || edit.after === undefined || text.includes(edit.after))
  );
}

function replace(text: string, replacements: readonly Replacement[], where: string): string {
  for (const { from, to, count = 1 } of replacements) {
    const found = occurrences(text, from);
    if (found !== count) {
      throw new Error(
        `${where}: expected ${count} of ${quote(from)}, found ${found}. Upstream drifted: update the codemod.`,
      );
    }
    text = text.replaceAll(from, to);
  }
  return text;
}

/**
 * A transform that applies `edits` to the file whose path ends with one of its keys (the longest). The declaration edits are applied
 * first, then the file edits, to the text they left. A file that already has every edit is left alone.
 */
export function anchoredEdits(repo: string, edits: AnchoredEdits): Transform<TypesMap> {
  return async (root) => {
    const file = root.filename();
    // The longest path the file's ends with, so `api/build.gradle.kts` is not taken for `build.gradle.kts`.
    const key = Object.keys(edits)
      .filter((path) => file === path || file.endsWith(`/${path}`))
      .reduce<string | undefined>(
        (longest, path) => (path.length > (longest?.length ?? -1) ? path : longest),
        undefined,
      );
    if (key === undefined) throw new Error(`${file}: ${repo} has no edit for this file`);
    const fileEdits = edits[key]!;
    const rootNode = root.root();
    if (fileEdits.every((edit) => applied(rootNode.text(), edit))) return null;

    const nodeEdits = [];
    for (const edit of fileEdits) {
      if (edit.kind === undefined) continue;
      // oxlint-disable-next-line typescript/no-unsafe-type-assertion -- the node kind is checked at runtime
      const matches = rootNode.findAll({ rule: { kind: edit.kind as never } }).filter((node) => {
        const text = node.text();
        return (
          (edit.startsWith === undefined || text.startsWith(edit.startsWith)) &&
          (edit.includes === undefined || text.includes(edit.includes))
        );
      });
      const name = `${edit.kind} ${quote(edit.startsWith ?? edit.includes ?? "")}`;
      if (matches.length !== 1) {
        throw new Error(
          `${file}: expected one ${name}, found ${matches.length}. Upstream drifted: update the codemod.`,
        );
      }
      const node = matches[0]!;
      const text = replace(node.text(), edit.replacements, `${file}: in ${name}`);
      nodeEdits.push(node.replace(text + (edit.after ?? "")));
    }

    let text = nodeEdits.length > 0 ? rootNode.commitEdits(nodeEdits) : rootNode.text();
    for (const edit of fileEdits) {
      if (edit.kind === undefined) text = replace(text, edit.replacements, file);
    }
    return text;
  };
}
