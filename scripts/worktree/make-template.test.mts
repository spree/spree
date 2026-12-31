import assert from 'node:assert/strict'
import { type ChildProcess, spawn, spawnSync } from 'node:child_process'
import { once } from 'node:events'
import fs from 'node:fs'
import path from 'node:path'
import { type TestContext, test } from 'node:test'
import { setTimeout as delay } from 'node:timers/promises'
import { testEnv, testRepo } from '../lib/test-repo.mts'

const source = 'spree/core/db/migrate/1_add_a.rb'
const installed = 'server/db/migrate/7_add_a.spree.rb'
const origin = '# This migration comes from spree (originally 1)\n'

// A main checkout with a server/, whose Rails and Postgres only log their calls.
function setup(t: TestContext) {
  const { root, git, write, commit } = testRepo(t, {
    [source]: 'new\n',
    '.gitignore': '/server\n/tmp\n',
  })
  for (const script of [
    'lib.sh',
    'make-template.sh',
    'with-template-lock.sh',
    'refresh-migrations.mts',
    'setup.sh',
    'setup-database.sh',
  ])
    fs.cpSync(path.join(import.meta.dirname, script), path.join(root, 'scripts/worktree', script))
  fs.cpSync(
    path.join(import.meta.dirname, '../test/with-slot'),
    path.join(root, 'scripts/test/with-slot'),
  )
  commit()

  write(
    'server/config/database.yml',
    `development:\n  database: <%= ENV['DATABASE_NAME'] %>\ntest:\n  database: <%= ENV['DATABASE_NAME_TEST'] %>\n`,
  )
  write(
    'server/config/environments/development.rb',
    String.raw`config.hosts << /.*\.localhost(:\d+)?/`,
  )
  write(installed, `${origin}old\n`)
  const log = 'echo "${SPREE_TEMPLATE_LOCKED:+locked }$(basename "$0") $*" >> "$LOG"\n'
  write(
    'server/bin/rails',
    `#!/bin/sh\n${log}case $1 in runner) printf __RESOLVED__$DATABASE_NAME;; *) sleep \${REBUILD_SECONDS:-0};; esac\n`,
    0o755,
  )
  for (const command of ['bundle', 'pnpm', 'createdb', 'rsync'])
    write(`tmp/bin/${command}`, `#!/bin/sh\n${log}`, 0o755)
  // Postgres lists the template as its only database.
  write(
    'tmp/bin/psql',
    `#!/bin/sh\n${log}case $* in *-lqt*) echo spree_worktree_template;; esac\n`,
    0o755,
  )

  const env: NodeJS.ProcessEnv = {
    ...testEnv,
    HOME: path.join(root, 'tmp/home'),
    LOG: path.join(root, 'tmp/log'),
    PATH: `${path.join(root, 'tmp/bin')}:${process.env.PATH}`,
  }
  const script = path.join(root, 'scripts/worktree/make-template.sh')
  const build = () => spawnSync(script, { cwd: root, encoding: 'utf8', env })
  const start = (): ChildProcess => {
    const child = spawn(script, { cwd: root, env, stdio: 'ignore' })
    t.after(() => child.kill())
    return child
  }
  const calls = () =>
    fs.existsSync(env.LOG as string) ? fs.readFileSync(env.LOG as string, 'utf8') : ''
  const read = (file: string) => fs.readFileSync(path.join(root, file), 'utf8')
  return { root, git, write, env, build, start, calls, read }
}

test('records the commit a template was built from, unless its sources had changes', (t) => {
  const { git, write, build, calls } = setup(t)
  write(source, 'uncommitted\n')
  const dirty = build()
  assert.equal(dirty.status, 0, dirty.stderr)
  assert.match(calls(), /rails db:drop/)
  assert.doesNotMatch(calls(), /COMMENT/)

  git('checkout', '-q', source)
  write('unrelated.txt', '')
  assert.equal(build().status, 0)
  assert.match(
    calls(),
    new RegExp(`COMMENT ON DATABASE .* IS '${git('rev-parse', 'HEAD').trim()}'`),
  )
})

test('records no commit when the sources cannot be checked', (t) => {
  const { write, build, calls } = setup(t)
  write('.git/index', 'corrupt')
  assert.notEqual(build().status, 0)
  assert.doesNotMatch(calls(), /db:drop|COMMENT/)
})

test('updates installed gem migrations and leaves the others', (t) => {
  const { write, build, read } = setup(t)
  const own = 'server/db/migrate/8_own.rb'
  const removed = 'server/db/migrate/9_removed.spree.rb'
  const frozen = 'server/db/migrate/10_frozen.spree.rb'
  // Rails installs decimal_19_4 as decimal194.
  const numbered = 'server/db/migrate/11_to_decimal194.spree.rb'
  write('spree/core/db/migrate/1_to_decimal_19_4.rb', 'new\n')
  write(numbered, `${origin}old\n`)
  write(own, 'own\n')
  write(removed, `${origin}removed\n`)
  write('spree/core/db/migrate/2_frozen.rb', '# frozen_string_literal: true\n\nnew\n')
  write(
    frozen,
    '# frozen_string_literal: true\n\n# This migration comes from spree (originally 2)\nold\n',
  )

  const result = build()
  assert.equal(result.status, 0, result.stderr)
  assert.equal(read(installed), `${origin}new\n`)
  assert.equal(read(numbered), `${origin}new\n`)
  assert.equal(read(own), 'own\n')
  assert.equal(read(removed), `${origin}removed\n`)
  assert.equal(
    read(frozen),
    '# frozen_string_literal: true\n\n# This migration comes from spree (originally 2)\nnew\n',
  )
})

test('rebuilds one at a time', { timeout: 60_000 }, async (t) => {
  const { env, start, calls } = setup(t)
  env.REBUILD_SECONDS = '1'
  const first = start()
  while (!calls().includes('db:drop')) {
    assert.equal(first.exitCode, null, 'the first rebuild ended before it started on the database')
    await delay(20)
  }
  const second = start()
  const codes = await Promise.all([once(first, 'exit'), once(second, 'exit')])
  assert.deepEqual(
    codes.map(([code]) => code),
    [0, 0],
  )
  const order = calls().match(/db:drop|COMMENT/g)
  assert.deepEqual(order, ['db:drop', 'COMMENT', 'db:drop', 'COMMENT'])
})

test('copies the migrations and the database for a worktree under the lock, but installs without it', (t) => {
  const { root, git, write, env, calls } = setup(t)
  const starter = path.join(root, 'tmp/starter')
  fs.cpSync(path.join(root, 'server'), starter, { recursive: true })
  for (const args of [
    ['init', '-q'],
    ['add', '-A'],
    ['commit', '-qm', 'starter'],
  ])
    git('-C', starter, '-c', 'user.name=t', '-c', 'user.email=t@example.com', ...args)
  git('worktree', 'add', '-q', 'tmp/worktree', '-b', 'other')
  const worktree = path.join(root, 'tmp/worktree')
  write('tmp/worktree/storefront/.env.local', '')

  const { status, stderr } = spawnSync(path.join(worktree, 'scripts/worktree/setup.sh'), {
    cwd: worktree,
    encoding: 'utf8',
    env: {
      ...env,
      GIT_CONFIG_COUNT: '1',
      GIT_CONFIG_KEY_0: `url.${starter}.insteadOf`,
      GIT_CONFIG_VALUE_0: 'https://github.com/spree/spree-starter.git',
    },
  })
  assert.equal(status, 0, stderr)
  assert.match(
    calls(),
    /^locked rsync .*\n(.*\n)*locked createdb .* -T spree_worktree_template spree_dev_other_/m,
  )
  assert.match(calls(), /^bundle install/m)
  assert.match(calls(), /^pnpm install/m)
})
