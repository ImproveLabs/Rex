# @-/dev.improve.rexc.configs.patching.anchored-edits

The edit engine of Rexc's codemods (`../codemods/*`): `anchoredEdits(repo, edits)` makes the `codemod jssg run`
transform that applies them.

Edits are keyed by the file's path in the upstream repository. A `DeclarationEdit` replaces exact text inside one
declaration, the single node of its syntax `kind` whose text starts with `startsWith` (and includes `includes`), so it
cannot touch anything else. A `FileEdit` (no `kind`) replaces exact text in the whole file, after the declaration edits:
for text outside any declaration, such as imports, or files the codemod CLI has no grammar for, such as
`CMakeLists.txt`. Each `from` must occur exactly once (or `count` times) where it is applied, so an edit fails, naming
the file and the anchor, when upstream's text drifts. A file that already has every edit is left alone.
