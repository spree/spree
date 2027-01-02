import { PNPM_PACKAGE_MANAGER, SPREE_PACKAGES_RANGE } from '../constants.js'
import type { PackageManager } from '../types.js'

/**
 * Root package.json for a generated project: the `spree` convenience scripts
 * plus `@spree/cli` / `@spree/docs` as dependencies. On pnpm scaffolds (the
 * default) it also pins `packageManager: pnpm@<version>+sha512.<hash>`; omitted
 * for npm/yarn, which don't read it and corepack would misfire on.
 */
export function rootPackageJsonContent(name: string, pm: PackageManager = 'pnpm'): string {
  const pkg = {
    name,
    private: true,
    // One pin for every way pnpm arrives: an installed pnpm switches itself
    // to it, Corepack fetches and verifies it, pnpm/action-setup reads it in
    // CI, and the README's `npx pnpm@<version>` fallback names the same
    // release. Omitted for npm/yarn scaffolds — they don't read it, and a
    // pnpm pin would make corepack block yarn outright.
    ...(pm === 'pnpm' ? { packageManager: PNPM_PACKAGE_MANAGER } : {}),
    scripts: {
      dev: 'spree dev',
      stop: 'spree stop',
      down: 'docker compose down',
      upgrade: 'spree upgrade',
      eject: 'spree eject',
      logs: 'spree logs',
      'logs:worker': 'spree logs worker',
      seed: 'spree seed',
      'load-sample-data': 'spree sample-data',
      console: 'spree console',
      api: 'spree api',
      auth: 'spree auth',
      'api-key': 'spree api-key',
    },
    dependencies: {
      // The floor matches the CLI behavior this scaffold relies on (the
      // --quiet delegation, dev co-run, first-run setup, `spree add
      // seller-dashboard`, agent skills matched to the Spree version, running a
      // project on the Spree base image, and `spree docs`) — an older resolve
      // rejects the flags, silently drops an admin app, or does not treat a
      // base-image project as ejected. Bump it in lockstep with any new CLI capability
      // the scaffold calls, or the scaffold asks for something the pinned CLI
      // has never heard of.
      // SPREE_CLI_VERSION overrides the spec for testing unreleased CLIs —
      // a range, or a `file:`/`link:` path to a packed tarball / checkout
      // (mirrors the starter Dockerfile's ARG of the same name).
      '@spree/cli': process.env.SPREE_CLI_VERSION ?? '^3.9.0',
      // The docs carry the Spree version, so agents read the docs for the
      // Spree the server runs; `spree upgrade` moves them with it.
      // SPREE_DOCS_VERSION overrides the spec the same way, for testing
      // docs that aren't published yet.
      '@spree/docs': process.env.SPREE_DOCS_VERSION ?? SPREE_PACKAGES_RANGE,
    },
  }

  return `${JSON.stringify(pkg, null, 2)}\n`
}
