# Releasing

Rexc publishes `@improvelabs/rexc` and its five platform packages (`@improvelabs/rexc-<os>-<cpu>`) to npm when the
`production` branch is updated. The version is always the one in `hosts/node/package.json` on that commit.

## Ship a release

1. On `main`, bump `hosts/node/package.json` (and lockfile if needed) and merge as usual.
2. Push that commit to the release branch:

   ```sh
   git push origin main:production
   ```

The [Release workflow](../.github/workflows/release.yml) builds native artifacts, stages packages, runs verification,
publishes any package that is not already on npm at that version, then creates and pushes the git tag `v<version>` at
the same commit (if the tag does not exist yet). A push that does not change the version publishes nothing and
succeeds.

The workflow is generated: edit its TypeScript source,
[`release.wac.ts`](../packages/dev/improve/rexc/configs/github/workflows/release.wac.ts) and its job modules, and
`vp install` (or `vpx wac-fest generate`) writes `.github/workflows/release.yml`. Commit both. The steps it shares
with other ImproveLabs repositories come from [wac-fest](https://github.com/ImproveLabs/wac-fest).

To exercise the build and verification without publishing, run **Release** from the Actions tab with
**workflow_dispatch** (always a dry run).

## One-time setup

- In GitHub, configure the **`npm`** environment on ImproveLabs/Rex so only the **`production`** branch can deploy to
  it.
- On npmjs.com, register trusted publishing for each package (OIDC), for example:

  ```sh
  npm trust github @improvelabs/rexc --repo ImproveLabs/Rex --file release.yml --env npm --allow-publish
  npm trust github @improvelabs/rexc-darwin-arm64 --repo ImproveLabs/Rex --file release.yml --env npm --allow-publish
  npm trust github @improvelabs/rexc-darwin-x64 --repo ImproveLabs/Rex --file release.yml --env npm --allow-publish
  npm trust github @improvelabs/rexc-linux-arm64 --repo ImproveLabs/Rex --file release.yml --env npm --allow-publish
  npm trust github @improvelabs/rexc-linux-x64 --repo ImproveLabs/Rex --file release.yml --env npm --allow-publish
  npm trust github @improvelabs/rexc-win32-x64 --repo ImproveLabs/Rex --file release.yml --env npm --allow-publish
  ```

The workflow uses npm trusted publishing (no `NPM_TOKEN`). The publish job requires npm **11.5.1** or newer and refuses
to run unless the `production` commit is an ancestor of `origin/main`.