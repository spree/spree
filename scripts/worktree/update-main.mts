// Brings the main checkout up to date after a merge: pulls main, then rebuilds
// the template database when it was built from other migrations or seeds.
//
//   pnpm wt:update-main   # from any worktree; one run at a time per machine
import { execFileSync, spawnSync } from 'node:child_process'
import path from 'node:path'

const run = (cwd: string, command: string, ...args: string[]) =>
  execFileSync(command, args, { cwd, encoding: 'utf8', stdio: ['ignore', 'pipe', 'inherit'] })

// Git lists the main checkout first.
const worktrees = run(process.cwd(), 'git', 'worktree', 'list', '--porcelain')
const primary = worktrees.split('\n')[0].replace('worktree ', '')
const show = (command: string, ...args: string[]) => {
  const { status } = spawnSync(command, args, {
    cwd: primary,
    stdio: ['ignore', 'inherit', 'inherit'],
  })
  if (status !== 0) process.exit(status ?? 1)
}

const branch = run(primary, 'git', 'rev-parse', '--abbrev-ref', 'HEAD').trim()
if (branch !== 'main') {
  console.error(`${primary} is on ${branch}, not on main. Nothing was updated.`)
  process.exit(1)
}

console.log('▸ Pulling main')
show('git', 'pull', '--ff-only', 'origin', 'main')

// Empty when there is no template, or its last rebuild did not finish.
const query = 'source scripts/worktree/lib.sh; template_commit'
const builtFrom = run(primary, 'bash', '-c', query).trim()
const sources = [':(glob)spree/**/db/**', 'spree/core/app/services/spree/seeds']
const isCurrent =
  builtFrom !== '' &&
  spawnSync('git', ['diff', '--quiet', builtFrom, 'HEAD', '--', ...sources], {
    cwd: primary,
    stdio: 'ignore',
  }).status === 0

if (isCurrent) console.log('✓ The template database is current')
else show(path.join(primary, 'scripts/worktree/make-template.sh'))
