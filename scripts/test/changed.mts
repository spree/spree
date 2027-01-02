// Runs the specs that cover the files changed on this branch, engine by engine,
// through scripts/test/rspec. This is the local pass before a push; the full
// suite runs on CI, which is free for this public repository and already
// sharded twelve ways.
//
//   scripts/test/changed              # changes since the merge base with origin/main (or main),
//                                     # plus uncommitted work
//   scripts/test/changed --list       # only print what would run
//   SPREE_TEST_BASE=my-branch scripts/test/changed
//
// Files the mapping cannot place (factories, migrations, support files) are
// listed so you can decide whether they need the full suite.
//
// A green run records the files it tested, committed or not, in the git dir.
// Claude's push gate (.claude/hooks/pre-commit-gate.sh) refuses a push whose
// commit holds different files.
import { spawnSync } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { changedFiles, git, mergeBase, repoRoot } from '../lib/changes.mts'

const root = repoRoot(process.cwd())
const listOnly = process.argv.includes('--list')

// The tree object of the working tree as it is now, untracked files included,
// built in a scratch index so the real one is untouched.
function workingTreeId(): string | undefined {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'spree-tested-'))
  try {
    const index = path.join(dir, 'index')
    const realIndex = path.resolve(root, git(root, 'rev-parse', '--git-path', 'index').trim())
    if (fs.existsSync(realIndex)) fs.copyFileSync(realIndex, index)

    const options = {
      cwd: root,
      encoding: 'utf8',
      env: { ...process.env, GIT_INDEX_FILE: index },
    } as const
    if (spawnSync('git', ['add', '-A'], options).status !== 0) return
    return spawnSync('git', ['write-tree'], options).stdout.trim() || undefined
  } finally {
    fs.rmSync(dir, { recursive: true, force: true })
  }
}

// Splits a monorepo path into the engine directory and the path inside it.
function splitEngine(file: string): [engine: string, relative: string] | undefined {
  const match = file.match(/^(spree\/(?:providers\/)?[^/]+)\/(.+)$/s)
  if (match && fs.existsSync(path.join(root, match[1], 'spec'))) return [match[1], match[2]]
}

function specsFor(engine: string, relative: string): string[] {
  const engineDir = path.join(root, engine)
  const candidates: string[] = []

  if (relative.startsWith('spec/')) {
    if (relative.endsWith('_spec.rb')) candidates.push(relative)
  } else if (relative.startsWith('config/locales/')) {
    candidates.push('spec/i18n_spec.rb')
  } else {
    const app = relative.match(/^app\/(.+)\.rb$/)
    const lib = relative.match(/^lib\/(.+)\.rb$/)
    if (app) candidates.push(`spec/${app[1]}_spec.rb`)
    if (lib) candidates.push(`spec/lib/${lib[1]}_spec.rb`)
  }

  // An API controller is also exercised by the integration spec of the same
  // name (and the nested ones under it); a serializer by the integration specs
  // of its namespace that mention its resource.
  const controller = relative.match(/^app\/controllers\/(spree\/api\/v3\/.+)_controller\.rb$/)
  const serializer = relative.match(
    /^app\/serializers\/spree\/api\/v3\/(?:(admin|seller)\/)?(?:.+\/)?([a-z_]+)_serializer\.rb$/,
  )
  if (controller) {
    const spec = `spec/integration/${controller[1]}`
    candidates.push(`${spec}_spec.rb`, ...fs.globSync(`${spec}/**/*_spec.rb`, { cwd: engineDir }))
  } else if (serializer) {
    const [, namespace = 'store', resource] = serializer
    const pattern = `spec/integration/spree/api/v3/${namespace}/**/*${resource}*_spec.rb`
    candidates.push(...fs.globSync(pattern, { cwd: engineDir }))
  }

  return candidates.filter((spec) => fs.existsSync(path.join(engineDir, spec)))
}

const run = (command: string, ...args: string[]) =>
  spawnSync(path.join(root, command), args, { stdio: 'inherit' }).status === 0

const base = mergeBase(
  root,
  process.env.SPREE_TEST_BASE ? [process.env.SPREE_TEST_BASE] : undefined,
)
if (!base) {
  console.error(
    'Cannot find the merge base with main. Set SPREE_TEST_BASE to the branch to compare with.',
  )
  process.exit(1)
}

const files = changedFiles(root, base)
const specs = new Map<string, Set<string>>()
const unmapped: string[] = []

for (const file of files) {
  if (/\.mdx?$/.test(file)) continue

  const split = splitEngine(file)
  if (!split) continue

  const [engine, relative] = split
  const found = specsFor(engine, relative)
  if (found.length > 0) {
    specs.set(engine, new Set([...(specs.get(engine) ?? []), ...found]))
  } else if (!/^spec\/(dummy|support)\//.test(relative)) {
    unmapped.push(file)
  }
}

if (specs.size === 0) console.log('No changed Ruby files map to specs.')
for (const [engine, engineSpecs] of specs) {
  console.log(`▸ ${engine}: ${engineSpecs.size} spec file(s)`)
  for (const spec of [...engineSpecs].sort()) console.log(`    ${spec}`)
}

if (unmapped.length > 0) {
  console.log('▸ changed without a matching spec (CI runs the full suite for these):')
  for (const file of unmapped.sort()) console.log(`    ${file}`)
}

if (files.some((file) => file.startsWith('packages/') && !/\.mdx?$/.test(file))) {
  console.log(
    '▸ packages/ changed: run `pnpm turbo lint typecheck test build --force` from the repo root',
  )
}
if (files.some((file) => /^scripts\/.+\.mts$/.test(file))) {
  console.log('▸ scripts/ changed: run `pnpm check:scripts` from the repo root')
}
if (specs.has('spree/core') && !specs.has('spree/api')) {
  console.log('▸ core changed: the api suite is affected too and runs on CI')
}

// A key removed from English can be used by any gem's code.
const localesChanged = files.some((file) => /^spree\/.+\/config\/locales\//.test(file))
if (localesChanged) console.log('▸ locale files changed: scripts/lint/translations')

if (listOnly) process.exit()

const tree = workingTreeId()
const failed: string[] = []
if (localesChanged) {
  console.log('\n▸ checking for missing translations')
  if (!run('scripts/lint/translations')) failed.push('translations')
}
for (const [engine, engineSpecs] of specs) {
  const name = path.basename(engine)
  console.log(`\n▸ running ${name}`)
  if (!run('scripts/test/rspec', name, ...[...engineSpecs].sort())) failed.push(name)
}

if (failed.length > 0) {
  console.log(`\n✗ failures in: ${failed.join(', ')}`)
  process.exit(1)
}
if (tree) {
  fs.writeFileSync(
    path.join(git(root, 'rev-parse', '--absolute-git-dir').trim(), 'spree-tested'),
    `${tree}\n`,
  )
}
if (specs.size > 0) console.log('\n✓ changed specs green')
