# @-/dev.improve.rexc.configs.patching.generator

`vpx _patch-repos [repo …] [--force]` writes `repos.gen/<repo>` for each Git submodule in `repos/`: the files of the
commit checked out there, with every codemod in [`../codemods`](../codemods) that names the repository run on the
files it declares. Gradle and SwiftPM build `repos.gen/`; the submodules themselves are never edited. The root
`package.json` runs it after `vp install`.

A copy is rewritten only when its commit, a codemod or this generator changed (`repos.gen/<repo>.stamp.json`), so
native builds keep their caches. A declared file that is missing, or that its codemod leaves unchanged, fails the
run: upstream moved it, or the codemod's anchors drifted, and a copy without that edit would build without Rexc's
change. Runs are serialized with a lock on `repos.gen/`.

A codemod package (`codemods/<name>/`) has `codemod.ts` (a [jssg](https://docs.codemod.com/jssg) transform),
`patch.json` (`{ "repo": "<submodule name>", "bundles": [{ "path", "language" }] }`), `README.md`, and
`__tests__/`, whose test compares `codemodDiff` with the committed `__tests__/expected.patch`. Several packages may
patch one repository; no two may edit the same file.

| Module | Does |
| --- | --- |
| `patch-repos-command.ts` | The citty command (`patchReposCommand`) |
| `patch-repos.ts` | `patchRepos`: copying a commit, running the codemods, the checks, the stamp |
| `patch-config.ts` | Finding codemod packages and reading `patch.json` |
| `codemod-diff.ts` | `codemodDiff`: the diff one codemod package makes to upstream, for its test |
| `repos.ts` | The submodules in `repos/`, their checked-out and pinned commits |
