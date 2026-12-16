export const DEFAULT_SPREE_PORT = 3000
export const STOREFRONT_PORT = 3001
export const DASHBOARD_PORT = 5173
// Seller panel dev server; 5174 matches @spree/cli's own default.
export const SELLER_DASHBOARD_PORT = 5174

export const STOREFRONT_REPO = 'https://github.com/spree/storefront.git'

/**
 * The pnpm a new project pins: the `packageManager` field of its root
 * package.json, with the tarball's sha512 so Corepack verifies what it
 * downloads. The one place the version is set — the `npx` fallback for
 * machines without pnpm ({@link PNPM_VERSION}) runs this same release, so
 * Corepack, a standalone install, Homebrew and `npx` all agree.
 */
export const PNPM_PACKAGE_MANAGER =
  'pnpm@12.26.0+sha512.5b4e5e08e703dcbc8bfe091e747d1cf70b3449d96da39137b050cb4904f3eaa4ce3cf9e45fb09a3290a64f03d8e8b370f95b90ef9a937fd00fb39f83348345a9'

/** The bare version of {@link PNPM_PACKAGE_MANAGER}, e.g. `12.26.0`. */
export const PNPM_VERSION = PNPM_PACKAGE_MANAGER.replace(/^pnpm@/, '').split('+')[0]

export const SERVER_REPO = 'https://github.com/spree/spree-starter.git'

declare const __SPREE_PACKAGES_RANGE__: string

/**
 * The range a new project declares for the packages that carry the Spree
 * version: the major of the Spree release this build ships with (`^6.0.0-0`),
 * which resolves to the newest release, the one the `latest` image runs.
 * `spree upgrade` then moves them with the server.
 */
export const SPREE_PACKAGES_RANGE: string = __SPREE_PACKAGES_RANGE__
