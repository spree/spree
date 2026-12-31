import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import fs from 'node:fs'
import path from 'node:path'
import { type TestContext, test } from 'node:test'
import { testEnv, testRepo } from '../lib/test-repo.mts'

const migration = 'spree/core/db/migrate/1_a.rb'
const lib = fs.readFileSync(path.join(import.meta.dirname, 'lib.sh'), 'utf8')

// A main checkout one merge behind its origin, and a worktree to run from.
function setup(t: TestContext, merged: string) {
  const { root, git, write, commit } = testRepo(t, {
    'a.txt': 'a',
    [migration]: 'a',
    '.gitignore': '/tmp\n',
    'scripts/worktree/lib.sh': `${lib}\ntemplate_commit() { cat "$TEMPLATE_COMMIT" 2>/dev/null || true; }\n`,
  })
  write('scripts/worktree/make-template.sh', '#!/bin/sh\necho rebuilt\n', 0o755)
  commit()
  const before = git('rev-parse', 'HEAD').trim()
  write(merged, 'b')
  commit()
  git('init', '-q', '--bare', 'tmp/origin.git')
  git('remote', 'add', 'origin', path.join(root, 'tmp/origin.git'))
  git('push', '-q', 'origin', 'feature:main')
  git('checkout', '-q', '-B', 'main', before)
  git('worktree', 'add', '-q', 'tmp/worktree', '-b', 'other')

  const recorded = path.join(root, 'tmp/template-commit')
  const update = () =>
    spawnSync(process.execPath, [path.join(import.meta.dirname, 'update-main.mts')], {
      cwd: path.join(root, 'tmp/worktree'),
      encoding: 'utf8',
      env: { ...testEnv, TEMPLATE_COMMIT: recorded },
    })
  const record = (sha: string) => fs.writeFileSync(recorded, sha)
  const isPulled = () => fs.readFileSync(path.join(root, merged), 'utf8') === 'b'
  return { git, before, update, record, isPulled }
}

for (const source of [
  migration,
  'spree/core/lib/spree/upgrades/6_2_to_6_3/manifest.yml',
  'spree/core/app/services/spree/stores/provision_defaults.rb',
]) {
  test(`pulls main and rebuilds the template when a merge added ${source}`, (t) => {
    const { before, update, record, isPulled } = setup(t, source)
    record(before)
    const result = update()
    assert.equal(result.status, 0, result.stderr)
    assert.match(result.stdout, /rebuilt/)
    assert.ok(isPulled())
  })
}

test('keeps a template that has the same migrations and seeds', (t) => {
  const { before, update, record, isPulled } = setup(t, 'a.txt')
  record(before)
  const result = update()
  assert.equal(result.status, 0, result.stderr)
  assert.doesNotMatch(result.stdout, /rebuilt/)
  assert.ok(isPulled())
})

test('rebuilds a template that is missing or was built from an unknown commit', (t) => {
  const { update, record } = setup(t, 'a.txt')
  assert.match(update().stdout, /rebuilt/)
  record('0123456789012345678901234567890123456789')
  assert.match(update().stdout, /rebuilt/)
})

test('changes nothing when the main checkout is on another branch or has diverged', (t) => {
  const { git, update, isPulled } = setup(t, migration)
  git('checkout', '-q', '-b', 'elsewhere')
  const result = update()
  assert.equal(result.status, 1)
  assert.match(result.stderr, /is on elsewhere, not on main/)

  git('checkout', '-q', 'main')
  const identity = ['-c', 'user.name=t', '-c', 'user.email=t@example.com']
  git(...identity, 'commit', '-q', '--allow-empty', '-m', 'local')
  const diverged = update()
  assert.notEqual(diverged.status, 0)
  assert.doesNotMatch(diverged.stdout, /rebuilt/)
  assert.ok(!isPulled())
})
