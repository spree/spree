import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import * as p from '@clack/prompts'
import type { Command } from 'commander'
import { execa } from 'execa'
import pc from 'picocolors'
import {
  INSTALL_PACKAGES,
  LIST_PACKAGES,
  MIGRATE,
  UPGRADE,
  updatePackagesCommand,
} from '../backend.js'
import { detectProject, findApiDir, hasMonorepoSpreePath, isEjectedProject } from '../context.js'
import {
  appServices,
  dockerCompose,
  dockerComposeCapture,
  dockerComposeExecOrRun,
  dockerStackProblem,
  isServiceRunning,
  primeBundleVolume,
  restartAppServices,
} from '../docker.js'
import {
  hasSpreeAgentSkills,
  installAgentSkills,
  installSkillsArgs,
  obsoleteSkillsMessage,
  resolveAgentSkillsRef,
  skillsFailureMessage,
} from '../lib/ai.js'
import { baseImageLine, planBaseImageMove } from '../lib/base-image.js'
import {
  isOlderVersion,
  RELEASE_LINE,
  type ReleaseLine,
  releaseLineFor,
} from '../lib/release-line.js'
import { runBackend } from '../runner.js'
import type { ProjectContext } from '../types.js'
import { APP_DIRS, detectPackageManager, generateRouteTree } from './add.js'

interface UpgradeFlags {
  plan?: boolean
  step?: string
  to?: string
  yes?: boolean
  /** False under `--no-base-image`, which keeps the project's own Docker files. */
  baseImage?: boolean
}

// One command for both project shapes. The server half depends on where the
// Rails app comes from: a prebuilt-image project pulls the new image (its
// entrypoint migrates when the containers are recreated), an ejected project
// bumps the Spree gems and migrates itself. The @spree/* packages of the root
// and the admin apps are bumped right after the server, before migrations and
// the spree:upgrade rake backfills, so a failing backfill can't leave the
// dashboards on the old release. The agent skills, when the project has them,
// move to the spree/agent-skills release for the server's Spree version right
// after the packages, for the same reason. Flags map to env vars on the rake task:
// --plan → DRY_RUN, --step → STEP, --to → TO. --plan and --step run the rake
// task alone. Inside an image (SPREE_CLI_RUNNER=direct) the gems, packages and
// project files are already built in, so only the rake task runs.
// The move onto the Spree base image is part of an upgrade to 6.1 or later;
// --no-base-image keeps the project's own Docker files.
export function registerUpgradeCommand(program: Command): void {
  withUpgradeOptions(
    program
      .command('upgrade')
      .description(
        'Upgrade Spree: the server, @spree/* packages, agent skills, migrations and data backfills',
      ),
  ).action(upgrade)

  // `update` predates the merge and only pulled the image. Kept one release
  // so existing projects' `update` package scripts keep working.
  withUpgradeOptions(program.command('update', { hidden: true })).action(
    async (flags: UpgradeFlags) => {
      p.log.warn(
        `${pc.bold('spree update')} is deprecated and will be removed in a future release — use ${pc.bold('spree upgrade')}.`,
      )
      await upgrade(flags)
    },
  )
}

function withUpgradeOptions(command: Command): Command {
  return command
    .option(
      '--plan',
      'list the data backfills a run would execute — for the installed Spree version, or the --to version; runs nothing else',
    )
    .option('--step <id>', 'run a single upgrade step by id (runs nothing else)')
    .option(
      '--to <version>',
      'explicit target version (auto-detected from the installed Spree otherwise)',
    )
    .option('--yes', 'skip prompts on automated steps')
    .option(
      '--no-base-image',
      'keep your Dockerfile and development compose file instead of moving them onto the Spree base image',
    )
}

async function upgrade(flags: UpgradeFlags): Promise<void> {
  const ctx = detectProject()
  if (ctx.mode === 'direct') {
    p.log.step(pc.bold(flags.plan ? 'Listing upgrade steps' : 'Running upgrade steps'))
    await runBackend(ctx, UPGRADE, { env: upgradeEnv(flags) })
    return
  }

  await assertUpgradeable(ctx.projectDir)

  if (flags.plan || flags.step) {
    await runRakeUpgrade(ctx, flags)
    if (!flags.plan) printPostUpgradeReminder(ctx.projectDir)
    return
  }

  // A prompt with no terminal to answer it ends the process with nothing done
  // and exit code 0, which a script or a coding agent reads as success.
  if (!flags.yes && !process.stdin.isTTY) {
    const keepsDockerFiles = flags.baseImage === false
    // The exact command, so the flags this run was given are not lost on the retry.
    const retry = [
      'spree upgrade --yes',
      ...(flags.to ? [`--to ${flags.to}`] : []),
      ...(keepsDockerFiles ? ['--no-base-image'] : []),
    ].join(' ')
    p.cancel(
      [
        `${pc.bold('spree upgrade')} asks before each step, and there is no terminal to ask in.`,
        `Re-run as ${pc.bold(retry)} to agree to them.`,
        ...(keepsDockerFiles
          ? []
          : [
              `From Spree 6.1 that moves the Docker build onto the Spree base image; add ${pc.bold('--no-base-image')} to keep your own Docker files.`,
            ]),
      ].join('\n'),
    )
    process.exit(1)
  }

  let line: ReleaseLine
  if (isEjectedProject(ctx.projectDir)) {
    const gemsUpdated = await runBundleUpdate(ctx.projectDir, flags)
    line = await serverReleaseLine(ctx.projectDir, { fromNewImage: false })
    const moved = await moveToBaseImage(ctx.projectDir, flags, line)
    await updateSpreePackages(ctx.projectDir, flags, line)
    await updateSpreeAgentSkills(ctx.projectDir, flags, line)
    await runMigrate(ctx, flags)
    await runRakeUpgrade(ctx, flags)
    // Puma loaded the old gems at boot; the rake steps ran in fresh processes.
    // After the move a restart is not enough: it keeps the container built
    // from the old Dockerfile.
    if (moved) await startOnBaseImage(ctx.projectDir)
    else if (gemsUpdated)
      await restartAppServices(
        ctx.projectDir,
        'Restarting the app to load the updated Spree packages',
      )
  } else {
    const imagePulled = await pullImage(ctx.projectDir, flags)
    line = await serverReleaseLine(ctx.projectDir, { fromNewImage: imagePulled })
    await moveToBaseImage(ctx.projectDir, flags, line)
    await updateSpreePackages(ctx.projectDir, flags, line)
    await updateSpreeAgentSkills(ctx.projectDir, flags, line)
    if (imagePulled) await recreateContainers(ctx.projectDir)
    await runRakeUpgrade(ctx, flags)
  }

  printPostUpgradeReminder(ctx.projectDir, line)
}

/**
 * The Spree version the server runs after its update, as the release line the
 * packages move to. The CLI that runs an upgrade was installed before it, so
 * the version built into it can be a release behind the server. A freshly
 * pulled image is read from a one-off container, since the running one still
 * has the old image until it is recreated.
 */
async function serverReleaseLine(
  projectDir: string,
  { fromNewImage }: { fromNewImage: boolean },
): Promise<ReleaseLine> {
  try {
    const stdout = fromNewImage
      ? (
          await execa(
            'docker',
            ['compose', 'run', '--rm', '--no-deps', '-T', 'web', 'bundle', 'list'],
            { cwd: projectDir },
          )
        ).stdout
      : await dockerComposeCapture(['bundle', 'list'], projectDir)
    const installed = stdout.match(/\bspree_core \(([^)\s]+)/)?.[1]
    if (installed) return releaseLineFor(installed, RELEASE_LINE)
  } catch {
    // Fall through to the version this CLI was built with.
  }
  p.log.warn(
    `Could not read the server's Spree version; moving the @spree/* packages to ${RELEASE_LINE.version}.`,
  )
  return RELEASE_LINE
}

async function confirmStep(message: string, flags: UpgradeFlags): Promise<boolean> {
  if (flags.yes) return true
  const confirmed = await p.confirm({ message, initialValue: true })
  if (p.isCancel(confirmed)) {
    p.cancel('Upgrade aborted.')
    process.exit(0)
  }
  return confirmed
}

/**
 * Moves the project's Docker build onto the Spree base image, from the first
 * Spree release that has one: the Dockerfile and the development compose file
 * are replaced with the stock ones. The move is the default, so an upgrade a
 * script or a coding agent runs with `--yes` makes it; `--no-base-image` keeps
 * the project's files. Returns whether the files were replaced. A project
 * already on the base image is left alone, and so is one whose server version
 * could not be read: the line built into the CLI is then a guess.
 */
export async function moveToBaseImage(
  projectDir: string,
  flags: UpgradeFlags,
  line: ReleaseLine,
): Promise<boolean> {
  if (line === RELEASE_LINE) return false
  const baseLine = baseImageLine(line.version)
  if (!baseLine) return false

  const guide = pc.cyan('https://spreecommerce.org/docs/developer/deployment/docker')
  const keep = () => {
    p.log.info(`Leaving the Docker build as it is. To move it by hand, see ${guide}.`)
    return false
  }
  const move = planBaseImageMove(projectDir, findApiDir(projectDir), baseLine)
  if (move.writes.length === 0) return false

  // The Gemfile is not replaced: only its Ruby line changes.
  const relative = (file: string) => path.relative(projectDir, file)
  const replaced = move.writes.filter(({ file }) => path.basename(file) !== 'Gemfile')
  const files = replaced.map(({ file }) => relative(file)).join(', ')
  const gemfile = move.writes.find(({ file }) => path.basename(file) === 'Gemfile')
  const gemfileNote = gemfile
    ? `, and loosens the Ruby pin in ${relative(gemfile.file)} to the minor version`
    : ''

  if (flags.baseImage === false) return keep()
  if (!flags.yes) {
    const replace = await p.confirm({
      message: `Move the Docker build onto the Spree base image, so your image gets security fixes by rebuilding? This replaces ${files} with the stock ones${gemfileNote}.`,
      initialValue: true,
    })
    if (p.isCancel(replace)) {
      p.cancel('Upgrade aborted.')
      process.exit(0)
    }
    if (!replace) return keep()
  }

  for (const { file, content } of move.writes) fs.writeFileSync(file, content)
  p.log.success(
    `The Docker build is now on ghcr.io/spree/spree-base:${baseLine} (${files}${gemfile ? `, ${relative(gemfile.file)}` : ''}).`,
  )
  p.log.info(
    `These files changed; ${pc.bold('git diff')} shows how. ` +
      `To keep your own Docker build, restore them and pass ${pc.bold('--no-base-image')} to later upgrades.`,
  )
  return true
}

/**
 * Starts the running app of an ejected project on the base image, once its
 * compose file names it. A restart would keep the old container, built from
 * the project's previous Dockerfile. Only the app is recreated: the database
 * and the other services stay as they are. A stopped app is left alone; its
 * next start reads the new file.
 */
async function startOnBaseImage(projectDir: string): Promise<void> {
  if (!(await isServiceRunning('web', projectDir))) return

  p.log.step(pc.bold('Starting the app on the Spree base image'))
  await dockerCompose(
    ['up', '-d', '--no-deps', '--force-recreate', ...(await appServices(projectDir))],
    projectDir,
    { stdio: 'inherit' },
  )
}

async function pullImage(projectDir: string, flags: UpgradeFlags): Promise<boolean> {
  if (!(await confirmStep('Pull the latest Spree image and recreate the containers?', flags))) {
    p.log.info('Skipping the image pull.')
    return false
  }

  p.log.step(pc.bold('docker compose pull'))
  await dockerCompose(['pull'], projectDir, { stdio: 'inherit' })
  return true
}

// The image's entrypoint runs db:prepare before Puma starts, and web's
// healthcheck only passes once Puma answers — so `--wait` returns with the
// migrations applied and the container ready for the rake step.
async function recreateContainers(projectDir: string): Promise<void> {
  p.log.step(pc.bold('Recreating containers and running migrations'))
  // Prime the shared bundle_cache volume with web alone first so the up
  // below doesn't race the copy-up if this follows a `down -v` (cold volume).
  await primeBundleVolume(projectDir)
  await dockerCompose(['up', '-d', '--wait'], projectDir, { stdio: 'inherit' })
}

// Upgrade migrates the DB and runs spree:upgrade rake against the project's
// REAL Postgres + warm bundle_cache. A one-off `compose run` reaches the same
// named volumes (`run`'s depends_on cold-starts postgres, like db:reset), so
// each step falls back to one when web is down. Cheap pre-checks: monorepo-edge
// + the compose stack being inspectable at all.
async function assertUpgradeable(projectDir: string): Promise<void> {
  const refuse = (lines: string[]): never => {
    p.cancel(lines.join('\n'))
    process.exit(1)
  }

  if (hasMonorepoSpreePath(projectDir)) {
    refuse([
      'This is a monorepo edge project (SPREE_PATH set in .env).',
      `Run the upgrade from the monorepo root with ${pc.bold('pnpm server:*')} — the`,
      'project-local docker-compose.yml is not the running config here.',
    ])
  }

  try {
    await isServiceRunning('web', projectDir)
  } catch (err) {
    // `compose ps` itself failed: daemon down, broken/stale compose, unknown
    // service. (Backstop for a stale API directory that slipped past
    // detectProject re-rooting.)
    refuse(dockerStackProblem(err, 'spree upgrade'))
  }
}

async function runBundleUpdate(projectDir: string, flags: UpgradeFlags): Promise<boolean> {
  if (!(await confirmStep('Update the Spree packages?', flags))) {
    p.log.info('Skipping the Spree package update.')
    return false
  }

  // Scope to spree* gems to avoid surprise major bumps on unrelated deps.
  const spreeGems = await detectSpreeGems(projectDir)
  if (spreeGems.length === 0) {
    throw new Error(
      'No Spree packages detected in the backend dependencies. ' +
        'Confirm the project has `gem "spree"` (or `spree_core`) in its Gemfile.',
    )
  }

  const gems = unpinImageProcessing(projectDir) ? [...spreeGems, 'image_processing'] : spreeGems
  p.log.step(pc.bold(`Updating ${gems.join(' ')}`))
  await dockerComposeExecOrRun(updatePackagesCommand(gems), projectDir)
  return true
}

// Spree 6.1 needs image_processing 2, and projects created before it pin the
// gem to 1.x in their Gemfile. Bundler answers that by keeping Spree on 6.0,
// with no error. Without the version the gem moves with Spree.
const IMAGE_PROCESSING_1 =
  /^(\s*gem\s+['"]image_processing['"])\s*,\s*['"](?:~>|=)?\s*1(?:\.[\d.]*)?['"]/m

/** @returns whether the Gemfile pinned image_processing to 1.x and no longer does */
export function unpinImageProcessing(projectDir: string): boolean {
  // A bare starter clone keeps the Rails app, and its Gemfile, at the project root.
  const nested = path.join(projectDir, findApiDir(projectDir), 'Gemfile')
  const gemfile = fs.existsSync(nested) ? nested : path.join(projectDir, 'Gemfile')
  if (!fs.existsSync(gemfile)) return false
  const source = fs.readFileSync(gemfile, 'utf-8')
  if (!IMAGE_PROCESSING_1.test(source)) return false

  fs.writeFileSync(gemfile, source.replace(IMAGE_PROCESSING_1, '$1'))
  p.log.info(
    `Removed the 1.x version from ${pc.bold('image_processing')} in the Gemfile: Spree 6.1 needs version 2.`,
  )
  return true
}

// A bundle out of sync with Gemfile.lock (a pulled lockfile change, a cold
// bundle_cache volume, an un-checked-out git source) makes `bundle list` fail.
// `bundle install` is the fix every time, so run it and list again rather than
// sending the operator off to run it by hand.
export async function detectSpreeGems(projectDir: string): Promise<string[]> {
  try {
    return await listSpreeGems(projectDir)
  } catch {
    p.log.step(
      pc.bold('Installing backend dependencies') +
        pc.dim(' — they are out of sync with the lockfile'),
    )
    await dockerComposeExecOrRun(INSTALL_PACKAGES, projectDir)
  }

  try {
    return await listSpreeGems(projectDir)
  } catch (err) {
    const e = err as { stderr?: string }
    throw new Error(
      'Could not list the Spree packages in the web container, even after reinstalling the backend dependencies.' +
        (e.stderr?.trim() ? `\n\n${e.stderr.trim()}` : ''),
    )
  }
}

// Filter in JS rather than piping through grep: `bundle list` exits 0 even
// with zero spree gems, so a nonzero exit unambiguously means bundler itself
// errored.
async function listSpreeGems(projectDir: string): Promise<string[]> {
  const stdout = await dockerComposeCapture(LIST_PACKAGES, projectDir)
  return stdout
    .split('\n')
    .map((line) => line.trim())
    .filter((line) => line.startsWith('spree'))
}

async function runMigrate(ctx: ProjectContext, flags: UpgradeFlags): Promise<void> {
  if (!(await confirmStep('Install + run pending migrations?', flags))) {
    p.log.info('Skipping migrations.')
    return
  }
  p.log.step(pc.bold('Installing + running pending migrations'))
  await runBackend(ctx, MIGRATE)
}

async function runRakeUpgrade(ctx: ProjectContext, flags: UpgradeFlags): Promise<void> {
  // --plan and --step already name the rake run the operator asked for.
  const explicit = flags.plan || flags.step
  if (!explicit && !(await confirmStep('Run the Spree upgrade tasks (data backfills)?', flags))) {
    p.log.info('Skipping the upgrade tasks.')
    return
  }

  p.log.step(pc.bold('Running upgrade steps'))
  await runBackend(ctx, UPGRADE, { env: upgradeEnv(flags) })
}

// Flags map to env vars so production and dev runs share the same path.
function upgradeEnv(flags: UpgradeFlags): Record<string, string> {
  const env: Record<string, string> = {}
  if (flags.plan) env.DRY_RUN = '1'
  if (flags.step) env.STEP = flags.step
  if (flags.to) env.TO = flags.to
  return env
}

// A Spree package the project resolves from the registry. Local specs
// (workspace:, file:, link:, git URLs) point at code the operator manages.
const REGISTRY_SPEC = /^[\^~<>=\d*]|^latest$|^next$/

// A single version (`6.0.0-rc.7`) rather than a range. `update` keeps a
// declared range, and a single version is a range nothing else satisfies.
const EXACT_VERSION = /^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?$/

export interface SpreePackage {
  name: string
  spec: string
  dev: boolean
}

interface PackageJson {
  dependencies?: Record<string, string>
  devDependencies?: Record<string, string>
  packageManager?: string
}

/**
 * The @spree/* packages a package.json depends on through the registry —
 * what `spree upgrade` bumps there. Returns [] for a missing or unreadable file.
 */
export function detectSpreePackages(dir: string): SpreePackage[] {
  try {
    const pkg = JSON.parse(fs.readFileSync(path.join(dir, 'package.json'), 'utf-8')) as PackageJson
    return [
      ...Object.entries(pkg.dependencies ?? {}).map(([name, spec]) => ({ name, spec, dev: false })),
      ...Object.entries(pkg.devDependencies ?? {}).map(([name, spec]) => ({
        name,
        spec,
        dev: true,
      })),
    ].filter(({ name, spec }) => name.startsWith('@spree/') && REGISTRY_SPEC.test(spec))
  } catch {
    return []
  }
}

export function isExactVersion(spec: string): boolean {
  return EXACT_VERSION.test(spec)
}

function escapeRegExp(text: string): string {
  return text.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
}

function isReleasedPin(spec: string, line: ReleaseLine): boolean {
  return spec.includes('-') && !line.version.includes('-') && isOlderVersion(spec, line.version)
}

function isOlderLine(spec: string, line: ReleaseLine): boolean {
  const declared = spec.match(/(\d+)\./)
  return declared !== null && Number(declared[1]) < Number(line.version.split('.')[0])
}

/**
 * Rewrites the specs in a package.json that the update that follows could not
 * move to the Spree version the server runs, for packages released with Spree:
 *
 * - a range on an older version line: from 6.0 these packages share the Spree
 *   version, and `^1.0.0-rc.7` never resolves to 6.x on its own
 * - a release candidate pin, once the server is on a final version: pnpm 11's
 *   `update` writes a prerelease back as an exact version, so the pin is
 *   pnpm's rather than the operator's, and `6.0.0-rc.7` becomes `^6.0.0`
 * - `latest`, which follows npm rather than the server: projects created
 *   before `@spree/docs` carried the Spree version depend on
 *   `"@spree/docs": "latest"` (`next` is left as the operator's choice)
 *
 * Each becomes a `^` range on the server's version, which a locked prerelease
 * never satisfies, so the update installs it. Other exact versions are left
 * for the upgrade to install by name, so they stay exact. The file is edited
 * as text so its formatting is kept.
 *
 * @param dir directory holding the package.json
 * @param line the packages released with Spree and the version to move to
 * @returns the rewritten packages with their old and new ranges, [] when none
 */
export function moveToReleaseLine(
  dir: string,
  line: ReleaseLine = RELEASE_LINE,
): Array<{ name: string; from: string; to: string }> {
  const manifestPath = path.join(dir, 'package.json')
  let source: string
  let pkg: PackageJson
  try {
    source = fs.readFileSync(manifestPath, 'utf-8')
    pkg = JSON.parse(source)
  } catch {
    return []
  }

  const to = `^${line.version}`
  const moved = Object.entries({ ...pkg.dependencies, ...pkg.devDependencies })
    .filter(([name, spec]) => line.packages.includes(name) && REGISTRY_SPEC.test(spec))
    .filter(([, spec]) =>
      isExactVersion(spec)
        ? isReleasedPin(spec, line)
        : spec === 'latest' || isOlderLine(spec, line),
    )
    .map(([name, from]) => ({ name, from, to }))

  for (const { name, from } of moved) {
    const declaration = new RegExp(`("${escapeRegExp(name)}"\\s*:\\s*)"${escapeRegExp(from)}"`, 'g')
    source = source.replace(declaration, `$1"${to}"`)
  }
  if (moved.length > 0) fs.writeFileSync(manifestPath, source)
  return moved
}

/**
 * The package-manager arguments that move the given packages to the newest
 * release their declared range allows, without rewriting that range — the
 * same promise `bundle update` makes against the Gemfile. Yarn Berry's `up`
 * rewrites ranges unless it re-resolves (`-R`); Classic spells it `upgrade`.
 */
export function packageUpdateArgs(
  pm: string,
  packages: string[],
  projectDir: string,
  dir: string,
): string[] {
  if (pm !== 'yarn') return ['update', ...packages]
  return isYarnBerry(projectDir, dir) ? ['up', '-R', ...packages] : ['upgrade', ...packages]
}

/**
 * The package-manager arguments that install the given `name@version` specs
 * and record them as exact versions again, in the group they are declared in.
 */
export function packageAddArgs(pm: string, specs: string[], dev: boolean): string[] {
  if (pm === 'yarn') return ['add', '--exact', ...(dev ? ['--dev'] : []), ...specs]
  const command = pm === 'npm' ? 'install' : 'add'
  return [command, '--save-exact', ...(dev ? ['--save-dev'] : []), ...specs]
}

/**
 * The package-manager arguments that fold duplicate copies of a package into
 * one, or null where the package manager has no such command (Yarn Classic).
 * An updated package can pin a dependency, such as `@codemirror/view`, newer
 * than the copy the lockfile already holds for packages that take it by range;
 * the two copies then clash in type checks until they are folded together.
 */
export function packageDedupeArgs(pm: string, projectDir: string, dir: string): string[] | null {
  if (pm === 'yarn' && !isYarnBerry(projectDir, dir)) return null
  return ['dedupe']
}

function isYarnBerry(projectDir: string, dir: string): boolean {
  return [dir, projectDir].some((candidate) => {
    if (fs.existsSync(path.join(candidate, '.yarnrc.yml'))) return true
    try {
      const pkg = JSON.parse(
        fs.readFileSync(path.join(candidate, 'package.json'), 'utf-8'),
      ) as PackageJson
      const major = pkg.packageManager?.match(/^yarn@(\d+)\./)?.[1]
      return major !== undefined && Number(major) >= 2
    } catch {
      return false
    }
  })
}

// `update` leaves an exact version where it is, so a pinned app would stay on
// the old release while the server moves on. A pin on a package released with
// Spree that is older than the server's Spree version moves to it. A newer pin
// stays, since the server may not have moved (a skipped pull); any other pin is
// the operator's to move. A release candidate pin reaching a final version
// was already turned into a range (see moveToReleaseLine).
function pinnedOffRelease(packages: SpreePackage[], dev: boolean, line: ReleaseLine): string[] {
  return packages
    .filter((pkg) => pkg.dev === dev && isExactVersion(pkg.spec))
    .filter((pkg) => line.packages.includes(pkg.name))
    .filter((pkg) => isOlderVersion(pkg.spec, line.version))
    .map((pkg) => `${pkg.name}@${line.version}`)
}

// The project root carries @spree/cli; each admin app carries the dashboard
// packages and the Admin SDK. The storefront is the merchant's own fork, so
// its SDK bump stays theirs (see sdkAdvisory).
async function updateSpreePackages(
  projectDir: string,
  flags: UpgradeFlags,
  line: ReleaseLine,
): Promise<void> {
  const targets = ['.', ...APP_DIRS.map((dir) => path.join('apps', dir))]
    .map((relative) => ({ relative, dir: path.join(projectDir, relative) }))
    .map((target) => ({ ...target, packages: detectSpreePackages(target.dir) }))
    .filter((target) => target.packages.length > 0)
  if (targets.length === 0) return

  if (!(await confirmStep('Update the @spree/* packages of the project and admin apps?', flags))) {
    p.log.info('Skipping the @spree/* packages.')
    return
  }

  for (const target of targets) {
    const pm = detectPackageManager(projectDir, target.dir)
    // Before the rewrite below, so the reinstall matches the lockfile.
    if (pm === 'pnpm' && !(await moveToCurrentPnpm(target))) await reinstallFromOtherStore(target)
    for (const { name, from, to } of moveToReleaseLine(target.dir, line)) {
      p.log.info(`${name}: ${from} → ${to} ${pc.dim(`in ${target.relative}`)}`)
    }
    // Read again, since the rewrite above can turn a pin into a range.
    const packages = detectSpreePackages(target.dir)

    const ranged = packages.filter((pkg) => !isExactVersion(pkg.spec)).map((pkg) => pkg.name)
    if (ranged.length > 0) {
      await runPackageManager(pm, packageUpdateArgs(pm, ranged, projectDir, target.dir), target)
    }
    const pinnedDependencies = pinnedOffRelease(packages, false, line)
    if (pinnedDependencies.length > 0) {
      await runPackageManager(pm, packageAddArgs(pm, pinnedDependencies, false), target)
    }
    const pinnedDevDependencies = pinnedOffRelease(packages, true, line)
    if (pinnedDevDependencies.length > 0) {
      await runPackageManager(pm, packageAddArgs(pm, pinnedDevDependencies, true), target)
    }
    const dedupeArgs = packageDedupeArgs(pm, projectDir, target.dir)
    if (dedupeArgs) await runPackageManager(pm, dedupeArgs, target)

    // An updated dashboard can ship new routes; regenerate now so the next
    // dev start doesn't rewrite the file and reload the open page.
    if (target.relative !== '.') await generateRouteTree(target.dir)
  }
}

// The skills move to the release tagged for the Spree version the server now
// runs (the newest tag on its minor line), or to the main branch when that
// line has none yet. Every Spree skill of that release is installed, so skills
// it adds are picked up (skills the developer removed come back too). Projects
// whose skills-lock.json lists no Spree skills are not asked. A failed
// download only warns, since the server and packages are already done.
async function updateSpreeAgentSkills(
  projectDir: string,
  flags: UpgradeFlags,
  line: ReleaseLine,
): Promise<void> {
  if (!hasSpreeAgentSkills(projectDir)) return
  const ref = await resolveAgentSkillsRef(line.version)
  const target = ref ? `${ref}, the release for Spree ${line.version}` : 'the latest version'
  if (!(await confirmStep(`Update the Spree agent skills to ${target}?`, flags))) {
    p.log.info('Skipping the agent skills.')
    return
  }

  const packageManager = detectPackageManager(projectDir, projectDir)
  const s = p.spinner()
  s.start('Updating the Spree agent skills...')
  try {
    const leftover = await installAgentSkills(projectDir, packageManager, ref)
    s.stop(`Spree agent skills updated to ${ref ?? 'the main branch'}.`)
    if (leftover.length > 0) p.log.warn(obsoleteSkillsMessage(packageManager, leftover))
  } catch (err) {
    s.stop(pc.yellow('Spree agent skills were not updated.'))
    p.log.warn(skillsFailureMessage('updated', packageManager, installSkillsArgs(ref), err))
  }
}

// The pnpm new projects pin, with the tarball hash Corepack verifies, read
// from the dashboard template this CLI ships.
function currentPnpm(): string | undefined {
  const here = path.dirname(fileURLToPath(import.meta.url))
  for (const dir of [
    path.resolve(here, '../../templates/dashboard-starter'),
    path.resolve(here, 'templates/dashboard-starter'),
  ]) {
    try {
      const pin = JSON.parse(
        fs.readFileSync(path.join(dir, 'package.json'), 'utf-8'),
      ).packageManager
      if (typeof pin === 'string' && pin.startsWith('pnpm@')) return pin
    } catch {
      // Not in this layout.
    }
  }
  return undefined
}

const majorOf = (pin: string) => Number(pin.match(/^pnpm@(\d+)\./)?.[1] ?? Number.NaN)

// Kept identical to rootPnpmWorkspaceContent() in create-spree-app's
// src/templates/pnpm-workspace.ts, which new projects get.
const ROOT_WORKSPACE = `# The project root is a single package, not a workspace: each app under
# apps/ installs on its own. The empty list also stops pnpm from adopting a
# workspace in a parent directory.
packages: []

# pnpm waits a day before it installs a newly published version. Spree's own
# releases are exempt, so \`spree upgrade\` on the day of a Spree release can
# move @spree/cli and @spree/docs with the server.
minimumReleaseAgeExclude:
  - '@spree/*'
`

/**
 * Moves a directory that pins an older pnpm onto the pnpm new projects pin,
 * then reinstalls it, so the lockfile and \`node_modules\` are pnpm's own.
 * Projects created before Spree 6.1 pin pnpm 10 in the root and pnpm 11 in
 * the admin apps, and installed both with the root's: pnpm 11 then refuses
 * to update an app (ERR_PNPM_UNEXPECTED_STORE). A directory whose
 * package.json still holds a \`pnpm\` field, which pnpm 12 ignores, keeps its
 * pin; the upgrade guide says how to move it.
 *
 * @returns whether the directory moved
 */
export async function moveToCurrentPnpm(
  target: {
    relative: string
    dir: string
  },
  current: string | undefined = currentPnpm(),
): Promise<boolean> {
  const manifestPath = path.join(target.dir, 'package.json')
  let source: string
  let pkg: { packageManager?: string; pnpm?: unknown }
  try {
    source = fs.readFileSync(manifestPath, 'utf-8')
    pkg = JSON.parse(source)
  } catch {
    return false
  }
  const pinned = pkg.packageManager
  if (!pinned?.startsWith('pnpm@') || !current || !(majorOf(pinned) < majorOf(current)))
    return false
  if (pkg.pnpm !== undefined) {
    p.log.warn(
      `${target.relative} stays on ${pinned.split('+')[0]}: its package.json has a "pnpm" field, which ${current.split('+')[0]} ignores. ` +
        `See ${pc.cyan('https://spreecommerce.org/docs/developer/upgrades/6.0-to-6.1#move-to-pnpm-12')}.`,
    )
    return false
  }

  const moved = source.replace(
    /("packageManager"\s*:\s*)"[^"]*"/,
    (_, key: string) => `${key}${JSON.stringify(current)}`,
  )
  if (moved === source) return false
  fs.writeFileSync(manifestPath, moved)
  const workspace = path.join(target.dir, 'pnpm-workspace.yaml')
  if (target.relative === '.' && !fs.existsSync(workspace))
    fs.writeFileSync(workspace, ROOT_WORKSPACE)
  p.log.info(
    `${pinned.split('+')[0]} → ${current.split('+')[0]} ${pc.dim(`in ${target.relative}`)}`,
  )
  // Reinstalled from scratch, without asking, since the node_modules came
  // from the other version's store.
  await runPackageManager('pnpm', ['install', '--config.confirm-modules-purge=false'], target)
  return true
}

/**
 * Reinstalls a directory that kept its pin but whose `node_modules` came from
 * another pnpm store, such as an admin app pinning pnpm 11 that the root's
 * pnpm 10 installed: pnpm refuses to update it (ERR_PNPM_UNEXPECTED_STORE)
 * until it is reinstalled.
 */
export async function reinstallFromOtherStore(target: {
  relative: string
  dir: string
}): Promise<void> {
  let installedFrom: string | undefined
  try {
    const modules = fs.readFileSync(path.join(target.dir, 'node_modules', '.modules.yaml'), 'utf-8')
    installedFrom = modules.match(/"?storeDir"?\s*:\s*"?([^"\n,]+)"?/)?.[1]?.trim()
  } catch {
    return
  }
  if (!installedFrom) return

  let current: string
  try {
    current = (await execa('pnpm', ['store', 'path'], { cwd: target.dir })).stdout.trim()
  } catch {
    return
  }
  if (path.resolve(current) === path.resolve(installedFrom)) return

  p.log.info(
    `The dependencies in ${target.relative} were installed by another pnpm version; reinstalling them first.`,
  )
  await runPackageManager('pnpm', ['install', '--config.confirm-modules-purge=false'], target)
}

async function runPackageManager(
  pm: string,
  args: string[],
  target: { relative: string; dir: string },
): Promise<void> {
  p.log.step(`${pc.bold(`${pm} ${args.join(' ')}`)} ${pc.dim(`in ${target.relative}`)}`)
  await execa(pm, args, { cwd: target.dir, stdio: 'inherit' })
}

// We can detect the conventional create-spree-app storefront and tell the
// operator exactly what to bump.
export function sdkAdvisory(projectDir: string, line: ReleaseLine = RELEASE_LINE): string {
  const generic = 'Update @spree/sdk in any storefront or integration consuming the API'
  const pkgPath = path.join(projectDir, 'apps', 'storefront', 'package.json')
  if (!fs.existsSync(pkgPath)) return generic
  try {
    const pkg = JSON.parse(fs.readFileSync(pkgPath, 'utf-8')) as {
      dependencies?: Record<string, string>
      devDependencies?: Record<string, string>
    }
    const declared = pkg.dependencies?.['@spree/sdk'] ?? pkg.devDependencies?.['@spree/sdk']
    if (!declared) return generic
    if (line.packages.includes('@spree/sdk') && isOlderLine(declared, line)) {
      return `Update @spree/sdk in apps/storefront from ${declared} to ^${line.version}: from Spree 6.0 the SDK shares the Spree version`
    }
    return `Update @spree/sdk in apps/storefront (currently ${declared}) to the release matching the new Spree version`
  } catch {
    return generic
  }
}

// From Spree 6.1 the upgrade tasks add the scheduled jobs a release needs to
// the schedule of an app running from its own source; the change is the
// operator's to review and commit. An image carries its schedule with it.
// Without the server's version (a single step was run), nothing is claimed.
const SCHEDULES_JOBS_SINCE = '6.1.0-0'

export function scheduledJobsAdvisory(projectDir: string, line?: ReleaseLine): string {
  const added =
    line !== undefined &&
    isEjectedProject(projectDir) &&
    !isOlderVersion(line.version, SCHEDULES_JOBS_SINCE)
  return added
    ? 'Review any scheduled jobs the upgrade added to your schedule (config/recurring.yml) and commit the file'
    : 'Compare your scheduled jobs (config/recurring.yml) with the upgrade guide'
}

function printPostUpgradeReminder(projectDir: string, line?: ReleaseLine): void {
  p.note(
    [
      `The manifest only ran the ${pc.bold('automatable')} steps.`,
      '',
      "Don't forget the manual parts from the upgrade doc:",
      `  ${pc.dim(`- ${scheduledJobsAdvisory(projectDir, line)}`)}`,
      `  ${pc.dim(`- ${sdkAdvisory(projectDir, line ?? RELEASE_LINE)}`)}`,
      `  ${pc.dim('- Review the behavior changes listed in the upgrade guide')}`,
      `  ${pc.dim('- Audit custom decorators against renamed APIs')}`,
      '',
      `Full checklist: ${pc.cyan('https://spreecommerce.org/docs/developer/upgrades/quickstart')}`,
    ].join('\n'),
    'Next steps',
  )
}
