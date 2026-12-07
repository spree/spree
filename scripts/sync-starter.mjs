#!/usr/bin/env node
// Render packages/dashboard-starter (the monorepo-canonical source, which
// doubles as the plugin pipeline's CI consumer test) into a standalone
// template, rewriting the bits that only make sense inside the monorepo:
//
//   - `workspace:^` dependency ranges → floating ranges on the published
//     packages (newest release through 1.x, floored at the version being
//     released)
//   - `catalog:` ranges → the version pnpm-workspace.yaml's catalog names
//   - monorepo-only devDependencies dropped (the example plugin isn't on npm)
//   - biome.json extends the workspace root config → replaced with a
//     self-contained equivalent
//
// Everything else copies verbatim, including src/routeTree.gen.ts (committed
// by design — its diff on upgrade shows which admin pages changed).
//
// Runs at build time in @spree/cli and create-spree-app, targeting their
// `templates/dashboard-starter/` (gitignored; shipped inside the tarball via
// the dist copy). `prepublishOnly` rebuilds on publish, so the floor is
// always stamped from the versions being released — no template repo to keep
// in sync. (A public template repo can reuse this script as a second target
// later.)
//
// Usage: node scripts/sync-dashboard-starter.mjs <target-dir> [starter-package]
//
// `starter-package` names the directory under packages/ to render, defaulting
// to dashboard-starter. The seller panel ships the same way from
// seller-dashboard-starter, so the two share this script rather than drifting
// apart in two near-identical copies.
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { parse as parseYaml } from 'yaml'
import { alignedPackages, majorFloorRange } from './version-packages.mjs'

const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')

const target = process.argv[2]
if (!target) {
  console.error('Usage: node scripts/sync-dashboard-starter.mjs <target-dir> [starter-package]')
  process.exit(2)
}

const starterPackage = process.argv[3] ?? 'dashboard-starter'
const starterDir = path.join(repoRoot, 'packages', starterPackage)
if (!fs.existsSync(path.join(starterDir, 'package.json'))) {
  console.error(`No package.json under packages/${starterPackage} — is the name right?`)
  process.exit(2)
}
const targetDir = path.resolve(target)
fs.mkdirSync(targetDir, { recursive: true })

const EXCLUDE = new Set(['node_modules', 'dist', '.turbo', '.tanstack'])
const MONOREPO_ONLY_DEV_DEPS = new Set(['@spree/dashboard-plugin-example'])

// Bump deliberately (with an image-build test) — pnpm majors have changed
// install-policy behavior under existing lockfiles. Carries the tarball's
// sha512, so Corepack verifies what it downloads.
const TEMPLATE_PACKAGE_MANAGER =
  'pnpm@12.26.0+sha512.5b4e5e08e703dcbc8bfe091e747d1cf70b3449d96da39137b050cb4904f3eaa4ce3cf9e45fb09a3290a64f03d8e8b370f95b90ef9a937fd00fb39f83348345a9'

// Clear the target working tree (keep .git) so deletions in the monorepo
// propagate instead of accumulating stale files.
for (const entry of fs.readdirSync(targetDir)) {
  if (entry === '.git') continue
  fs.rmSync(path.join(targetDir, entry), { recursive: true, force: true })
}

fs.cpSync(starterDir, targetDir, {
  recursive: true,
  filter: (src) => !EXCLUDE.has(path.basename(src)),
})

// npm never packs `.gitignore` files (at any depth), so an embedded template
// would silently lose it and scaffolded apps would commit node_modules. Ship
// it as `gitignore.template`; the scaffolders rename it back after copying.
if (fs.existsSync(path.join(targetDir, '.gitignore'))) {
  fs.renameSync(path.join(targetDir, '.gitignore'), path.join(targetDir, 'gitignore.template'))
}

// --- package.json: pin published versions -----------------------------------

function publishedRange(name) {
  const dir = name.replace('@spree/', '')
  const manifestPath = path.join(repoRoot, 'packages', dir, 'package.json')
  const manifest = JSON.parse(fs.readFileSync(manifestPath, 'utf8'))
  if (manifest.private) {
    throw new Error(`${name} is private — it can't be a dependency of the synced template`)
  }
  // Packages released with Spree float over their whole major, floored at its
  // first release rather than at the version in this workspace: the CLI that
  // embeds this template releases on its own tag, possibly before that version
  // reaches npm, and a range on an unpublished version fails every install.
  const { version } = manifest
  if (alignedPackages().some((pkg) => pkg.name === name)) return majorFloorRange(version)
  return `^${version}`
}

const { catalog } = parseYaml(fs.readFileSync(path.join(repoRoot, 'pnpm-workspace.yaml'), 'utf8'))

function catalogRange(name) {
  if (!catalog?.[name])
    throw new Error(`${name} uses catalog: but pnpm-workspace.yaml's catalog has no entry for it`)
  return catalog[name]
}

const pkgPath = path.join(targetDir, 'package.json')
const pkg = JSON.parse(fs.readFileSync(pkgPath, 'utf8'))
for (const section of ['dependencies', 'devDependencies']) {
  const deps = pkg[section]
  if (!deps) continue
  for (const [name, range] of Object.entries(deps)) {
    if (MONOREPO_ONLY_DEV_DEPS.has(name)) {
      delete deps[name]
    } else if (typeof range === 'string' && range.startsWith('workspace:')) {
      deps[name] = publishedRange(name)
    } else if (range === 'catalog:') {
      deps[name] = catalogRange(name)
    }
  }
}
// Pin the package manager so scaffolded apps (and the Docker image builds
// that run `corepack enable pnpm` against them) use a known pnpm instead of
// whatever is latest — pnpm majors change install-policy defaults under
// existing lockfiles (pnpm 11 broke image rebuilds that way). Injected here rather than
// in the monorepo source, where the workspace root's pin governs.
pkg.packageManager = TEMPLATE_PACKAGE_MANAGER
fs.writeFileSync(pkgPath, `${JSON.stringify(pkg, null, 2)}\n`)

// --- pnpm-workspace.yaml: install policy for scaffolded apps -----------------
// Standalone-only (the monorepo workspace root governs inside the repo).
// trustLockfile: pnpm re-applies minimumReleaseAge (default 24h) to every
// lockfile entry, so an image rebuild whose committed lockfile references
// day-old packages fails; the committed lockfile is the trust anchor.
// The @spree/* exemption keeps Spree's own releases installable on day one.
fs.writeFileSync(
  path.join(targetDir, 'pnpm-workspace.yaml'),
  [
    'packages:',
    "  - '.'",
    '# Image rebuilds re-install the committed lockfile verbatim — without this,',
    "# pnpm's supply-chain re-validation (minimumReleaseAge) fails any build",
    '# whose lockfile references <24h-old packages you intentionally installed.',
    '# Fresh resolution on your machine still honors the age gate.',
    'trustLockfile: true',
    "# Spree's own releases shouldn't wait out the age gate — an upgrade right",
    '# after a Spree release would otherwise fail for a day.',
    'minimumReleaseAgeExclude:',
    "  - '@spree/*'",
    '',
  ].join('\n'),
)

// --- biome.json: inline the workspace root config ----------------------------

const rootBiome = JSON.parse(fs.readFileSync(path.join(repoRoot, 'biome.json'), 'utf8'))
const starterBiome = JSON.parse(fs.readFileSync(path.join(starterDir, 'biome.json'), 'utf8'))
const standaloneBiome = {
  $schema: rootBiome.$schema,
  vcs: rootBiome.vcs,
  linter: rootBiome.linter,
  formatter: rootBiome.formatter,
  javascript: rootBiome.javascript,
  css: rootBiome.css,
  assist: rootBiome.assist,
  // The starter's own file list (routeTree.gen.ts stays excluded); the
  // monorepo root's list is irrelevant outside the workspace.
  files: starterBiome.files,
}
fs.writeFileSync(path.join(targetDir, 'biome.json'), `${formatJson(standaloneBiome)}\n`)

// Biome keeps an array of plain values on one line when it fits the line
// width; JSON.stringify always breaks it up, so a fresh app would fail
// `biome check` on its own config.
function formatJson(value) {
  const lineWidth = rootBiome.formatter.lineWidth
  return JSON.stringify(value, null, 2).replace(
    /^( *)(.*)\[\n([^[\]{}]*?)\n *\]/gm,
    (expanded, indent, key, items) => {
      const inline = `${indent}${key}[${items.trim().split(/,\n */).join(', ')}]`
      return inline.length <= lineWidth ? inline : expanded
    },
  )
}

console.log(`Synced ${starterDir} → ${targetDir}`)
