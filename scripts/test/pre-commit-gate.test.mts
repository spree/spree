import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import fs from 'node:fs'
import path from 'node:path'
import { type TestContext, test } from 'node:test'
import { testEnv, testRepo } from '../lib/test-repo.mts'

const gate = path.join(import.meta.dirname, '../../.claude/hooks/pre-commit-gate.sh')
// Stands in for RuboCop and pnpm: fails where a file named lint-error exists.
const lint = '#!/bin/sh\n[ ! -e lint-error ]\n'

// The session starts in `main`. `worktree` is a worktree of the same repository
// and `storefront` a separate repository inside `main`.
function setup(t: TestContext) {
  const repo = testRepo(t, { 'README.md': '' })
  const main = repo.root
  const worktree = path.join(main, 'worktree')
  repo.write('bin/pnpm', lint, 0o755)
  repo.write('scripts/lint/rubocop', lint, 0o755)
  repo.commit()
  repo.git('worktree', 'add', '-q', worktree, '-b', 'other')
  repo.git('init', '-q', path.join(main, 'storefront'))

  const run = (command: string, cwd = main) =>
    spawnSync('bash', [gate], {
      cwd,
      encoding: 'utf8',
      input: JSON.stringify({ tool_input: { command }, cwd }),
      env: {
        ...testEnv,
        CLAUDE_PROJECT_DIR: main,
        PATH: `${path.join(main, 'bin')}:${process.env.PATH}`,
      },
    }).status
  const breakLint = (dir: string) => fs.writeFileSync(path.join(dir, 'lint-error'), '')
  return { main, worktree, run, breakLint }
}

test('blocks a commit in a worktree whose files fail lint', (t) => {
  const { worktree, run, breakLint } = setup(t)
  breakLint(worktree)
  assert.equal(run(`cd ${worktree} && git commit -m x`), 2)
  assert.equal(run(`git -C ${worktree} commit -m x`), 2)
  assert.equal(run('git commit -m x', worktree), 2)
})

test('ignores lint errors in the main checkout when the commit is in a clean worktree', (t) => {
  const { main, worktree, run, breakLint } = setup(t)
  breakLint(main)
  assert.equal(run(`cd ${worktree} && git commit -m x`), 0)
  assert.equal(run('git commit -m x'), 2)
})

test('skips a commit in another repository', (t) => {
  const { main, run, breakLint } = setup(t)
  breakLint(main)
  assert.equal(run('cd storefront && git commit -m x'), 0)
})

test('checks the main checkout when the command only visits another repository', (t) => {
  const { main, run, breakLint } = setup(t)
  const commands = [
    'cd storefront && git commit -m x && cd .. && git commit -m x',
    'git -C storefront commit -m x && git commit -m x',
    '(cd storefront && git status) && git commit -m x',
    '(cd storefront && git commit -m x); git commit -m x',
    'pushd storefront && git status && popd && git commit -m x',
  ]
  for (const command of commands) assert.equal(run(command), 0, command)
  breakLint(main)
  for (const command of commands) assert.equal(run(command), 2, command)
  assert.equal(run('(cd storefront && git commit -m "fix (x)")'), 0)
})
