import crypto from 'node:crypto'
import os from 'node:os'
import path from 'node:path'
import { execa } from 'execa'
import { PNPM_VERSION } from './constants.js'
import type { PackageManager } from './types.js'

/**
 * Pick the package manager for the generated project. An explicit invoking
 * agent wins (`yarn create` → yarn); everything else — `pnpm create`, plain
 * `npx create-spree-app` (where the npm user agent signals the default runner
 * rather than a choice) — gets pnpm, which the Spree packages and docs are
 * built around (strict peer resolution, single-instance dedupe). A machine
 * without pnpm still gets pnpm, run through `npx` (see {@link usePnpmViaNpx}).
 * `--use-npm`/`--use-yarn`/`--use-pnpm` override everything.
 */
export async function detectPackageManager(): Promise<PackageManager> {
  const agent = process.env.npm_config_user_agent ?? ''
  if (agent.startsWith('yarn')) return 'yarn'
  return 'pnpm'
}

/**
 * Whether pnpm is installed: we were started by it, or `pnpm --version`
 * answers. Any recent pnpm reads the project's `packageManager` pin and
 * switches itself to that release, so its own version doesn't matter.
 */
const PNPM_PROBE_OPTIONS = {
  stdio: 'ignore',
  cwd: os.homedir(),
  // pm-on-fail=ignore is pnpm 12's switch; manage-package-manager-versions
  // is the same switch in pnpm 9–11, which a user may still have installed.
  env: { pnpm_config_pm_on_fail: 'ignore', npm_config_manage_package_manager_versions: 'false' },
} as const

export async function isPnpmAvailable(): Promise<boolean> {
  if ((process.env.npm_config_user_agent ?? '').startsWith('pnpm/')) return true
  try {
    // Asks the pnpm on PATH, nothing else: run from the user's own home (not
    // the cwd or a shared temp dir, where a package.json pinning another
    // package manager would refuse it, or would make pnpm fetch and run the
    // pinned version) with pnpm's version switching off.
    await execa('pnpm', ['--version'], PNPM_PROBE_OPTIONS)
    return true
  } catch {
    return false
  }
}

// How this machine runs pnpm. Set once, before scaffolding starts.
let pnpmViaNpx = false

/**
 * Run pnpm as `npx pnpm@<pin>` instead of the `pnpm` on PATH — for machines
 * without pnpm (Node.js 25+ ships no Corepack). Nothing is installed globally
 * and PATH is left alone; npx caches the release, and puts its `pnpm` on PATH
 * for the commands it runs, so the Spree CLI's own `pnpm` calls work too.
 */
export function usePnpmViaNpx(enabled = true): void {
  pnpmViaNpx = enabled
}

export function isPnpmViaNpx(): boolean {
  return pnpmViaNpx
}

/**
 * `pm` as it is typed on this machine — for the commands we run and the ones
 * we print. Files written into the project keep plain `pnpm`: they are read on
 * other machines too.
 */
export function localCommand(pm: PackageManager): string {
  if (pm === 'pnpm' && pnpmViaNpx) return `npx pnpm@${PNPM_VERSION}`
  return pm
}

/** {@link runCommand} as typed on this machine (see {@link localCommand}). */
export function localRunCommand(pm: PackageManager): string {
  return pm === 'pnpm' ? localCommand(pm) : runCommand(pm)
}

/** {@link installCommand} as typed on this machine (see {@link localCommand}). */
export function localInstallCommand(pm: PackageManager): string {
  return pm === 'yarn' ? 'yarn' : `${localCommand(pm)} install`
}

/**
 * A printed command (`npx pnpm@12.26.0 install`) as execa arguments. The npx
 * pnpm fallback gets `-y`: it runs without a terminal to answer npx's install
 * prompt. Other npx commands (`npx spree` on npm scaffolds) run a local bin and
 * must never fetch a package of that name instead, so they get none.
 */
export function toExeca(command: string, extraArgs: readonly string[] = []): [string, string[]] {
  const [cmd, ...args] = command.split(' ')
  const fetchesPnpm = cmd === 'npx' && args[0]?.startsWith('pnpm@')
  return [cmd, [...(fetchesPnpm ? ['-y'] : []), ...args, ...extraArgs]]
}

/** The one-line permanent install we suggest after a run that used `npx`. */
export const PNPM_INSTALL_COMMANDS = [
  'npx get-pnpm',
  'curl -fsSL https://get.pnpm.io/install.sh | sh -',
] as const

export async function isDockerRunning(): Promise<boolean> {
  try {
    await execa('docker', ['info'], { stdio: 'ignore' })
    return true
  } catch {
    return false
  }
}

export function generateSecretKeyBase(): string {
  return crypto.randomBytes(64).toString('hex')
}

const ALPHANUMERIC = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789'

/**
 * A random alphanumeric string — the format `bin/rails db:encryption:init`
 * prints (`SecureRandom.alphanumeric(32)` per value).
 */
export function randomAlphanumeric(length = 32): string {
  let result = ''
  for (let i = 0; i < length; i++) {
    result += ALPHANUMERIC[crypto.randomInt(ALPHANUMERIC.length)]
  }
  return result
}

export interface EncryptionKeys {
  primaryKey: string
  deterministicKey: string
  keyDerivationSalt: string
}

/**
 * Active Record encryption keys for the scaffolded app. Spree encrypts webhook
 * signing keys, gateway customer ids and OAuth tokens at rest only when these
 * are set; spree-starter reads them from ACTIVE_RECORD_ENCRYPTION_* env vars.
 * Keep the same helper in @spree/cli (`spree encryption init`) in sync.
 */
export function generateEncryptionKeys(): EncryptionKeys {
  return {
    primaryKey: randomAlphanumeric(),
    deterministicKey: randomAlphanumeric(),
    keyDerivationSalt: randomAlphanumeric(),
  }
}

export function installCommand(pm: PackageManager): string {
  return pm === 'yarn' ? 'yarn' : `${pm} install`
}

/**
 * Package manager for commands run inside `apps/storefront/`. The storefront
 * template pins pnpm via `packageManager`, which corepack-managed Yarn
 * refuses to run against, so yarn scaffolds use pnpm there (the installed
 * one, or `npx pnpm@<pin>` — see {@link localCommand}). npm ignores the pin and
 * keeps working (and `--use-npm` machines often have no pnpm to fall back to).
 */
export function storefrontPm(pm: PackageManager): PackageManager {
  return pm === 'yarn' ? 'pnpm' : pm
}

/** Runner for a locally-installed bin (e.g. `npx spree`, `pnpm spree`). */
export function runCommand(pm: PackageManager): string {
  if (pm === 'npm') return 'npx'
  if (pm === 'yarn') return 'yarn'
  return 'pnpm'
}

/** Global-install command for a package (e.g. `npm install -g`, `pnpm add -g`). */
export function globalAddCommand(pm: PackageManager): string {
  if (pm === 'npm') return 'npm install -g'
  if (pm === 'yarn') return 'yarn global add'
  return 'pnpm add -g'
}

/**
 * The `cd` argument that reaches `dir` from where the user ran the command —
 * `my-store`, `projects/my-store` or an absolute path — quoted for the shell
 * when it holds anything beyond plain path characters.
 */
export function cdTarget(dir: string, cwd = process.cwd()): string {
  const target = path.relative(cwd, dir) || '.'
  if (process.platform === 'win32') {
    // PowerShell and cmd give meaning to `,`, `@`, `%` and more, so only
    // plain path characters (and a drive letter's `:`) stay unquoted.
    return /^[\w.:\\/-]+$/.test(target) ? target : `"${target}"`
  }
  if (/^[\w@%+=:,./-]+$/.test(target)) return target
  return `'${target.replace(/'/g, `'\\''`)}'`
}
