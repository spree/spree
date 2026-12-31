import assert from 'node:assert/strict'
import { execFile, spawn, spawnSync } from 'node:child_process'
import { once } from 'node:events'
import fs from 'node:fs'
import path from 'node:path'
import { type TestContext, test } from 'node:test'
import { promisify } from 'node:util'
import { testEnv, testRepo } from '../lib/test-repo.mts'

// Answers the pull request queries: by head branch, by base branch and by commit.
const gh = `#!/usr/bin/env bash
case "$2" in *"&base="*) cat "$STUBS/based-on.json" ;; */commits/*) cat "$STUBS/by-commit.json" ;; *) cat "$STUBS/pulls.json" ;; esac
`
const wt = `#!/usr/bin/env bash
branch="\${@: -1}"
force=(); case " $* " in *" --force "*) force=(--force) ;; esac
dir=$(git worktree list --porcelain | grep -B2 -xF "branch refs/heads/$branch" | sed -n 's/^worktree //p')
[[ " $* " == *" --no-delete-branch "* ]] || exit 1
if [ -n "$LATE_COMMIT" ]; then
  git -C "$dir" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m late
fi
git worktree remove "\${force[@]}" "$dir"
`

// A clone with an origin, and a pushed branch in its own worktree.
function setup(t: TestContext) {
  const { root, git, write } = testRepo(t, { 'a.txt': 'a', '.gitignore': '/storefront\n/tmp\n' })
  const lib = fs.readFileSync(path.join(import.meta.dirname, 'lib.sh'), 'utf8')
  write('scripts/worktree/lib.sh', lib)
  write('scripts/worktree/teardown.sh', '#!/bin/sh\necho "dropped $1"\n', 0o755)
  write('tmp/stubs/gh', gh, 0o755)
  write('tmp/stubs/wt', wt, 0o755)

  const worktree = path.join(root, 'tmp/worktree')
  git('init', '-q', '--bare', 'tmp/origin.git')
  git('remote', 'add', 'origin', path.join(root, 'tmp/origin.git'))
  git('checkout', '-q', 'main')
  git('worktree', 'add', '-q', worktree, 'feature')

  const inWorktree = (...args: string[]) => git('-C', worktree, ...args)
  const commit = (message: string) =>
    inWorktree(
      '-c',
      'user.name=t',
      '-c',
      'user.email=t@example.com',
      'commit',
      '-q',
      '--allow-empty',
      '-m',
      message,
    )
  commit('work')
  git('push', '-q', 'origin', 'main', 'feature')

  const pull = (attributes = {}) => ({
    number: 1,
    state: 'closed',
    merged_at: '2026-01-01T00:00:00Z',
    html_url: 'https://example.com/pull/1',
    head: { sha: git('rev-parse', 'feature').trim() },
    ...attributes,
  })
  const answer = (file: string, pulls: object[]) =>
    write(`tmp/stubs/${file}.json`, JSON.stringify(pulls))
  answer('pulls', [pull()])
  answer('based-on', [])

  const stubs = path.join(root, 'tmp/stubs')
  const script = path.join(import.meta.dirname, 'cleanup.mts')
  const env: NodeJS.ProcessEnv = { ...testEnv, STUBS: stubs, PATH: `${stubs}:${process.env.PATH}` }
  const cleanup = (args: string[] = [], cwd = worktree) =>
    spawnSync(process.execPath, [script, ...args], { cwd, encoding: 'utf8', env })
  // For tests that start servers: a blocked parent never reaps its children, so
  // a stopped server would still look alive. Rejects when the script fails.
  const cleanupInBackground = () =>
    promisify(execFile)(process.execPath, [script], { cwd: worktree, env })
  const left = () => ({
    worktree: fs.existsSync(worktree),
    local: git('branch', '--list', 'feature').trim() !== '',
    remote: git('ls-remote', 'origin', 'refs/heads/feature') !== '',
  })
  const refused = (result: ReturnType<typeof cleanup>, reason: RegExp) => {
    assert.equal(result.status, 1)
    assert.match(result.stderr, reason)
    assert.deepEqual(left(), { worktree: true, local: true, remote: true })
  }
  return {
    root,
    git,
    write,
    script,
    env,
    worktree,
    commit,
    pull,
    answer,
    cleanup,
    cleanupInBackground,
    left,
    refused,
  }
}

const gone = { worktree: false, local: false, remote: false }

async function listen(t: TestContext, cwd: string) {
  const code = "require('net').createServer().listen(0, () => console.log('up'))"
  const server = spawn(process.execPath, ['-e', code], {
    cwd,
    stdio: ['ignore', 'pipe', 'inherit'],
  })
  t.after(() => server.kill('SIGKILL'))
  await once(server.stdout, 'data')
  return server
}

test('removes a merged branch, its worktree, databases and remote branch', (t) => {
  const { cleanup, left } = setup(t)
  const result = cleanup()
  assert.equal(result.status, 0, result.stderr)
  assert.match(result.stdout, /dropped feature/)
  assert.deepEqual(left(), gone)
})

test('stops servers listening from the worktree and no others', async (t) => {
  const { root, worktree, cleanupInBackground } = setup(t)
  const inside = await listen(t, worktree)
  const outside = await listen(t, root)
  const exited = once(inside, 'exit')

  await cleanupInBackground()
  await exited
  assert.equal(outside.exitCode, null)
  assert.equal(outside.signalCode, null)
})

test('spares the portless proxy all worktrees share, even when it was started here', async (t) => {
  const { root, worktree, write, cleanupInBackground } = setup(t)
  write('tmp/stubs/portless', "require('net').createServer().listen(0, () => console.log('up'))")
  const args = [path.join(root, 'tmp/stubs/portless'), 'proxy', 'start']
  const proxy = spawn(process.execPath, args, {
    cwd: worktree,
    stdio: ['ignore', 'pipe', 'inherit'],
  })
  t.after(() => proxy.kill('SIGKILL'))
  await once(proxy.stdout, 'data')

  await cleanupInBackground()
  assert.equal(proxy.signalCode, null)
})

test('spares Mailpit when its path contains spaces', async (t) => {
  const { root, worktree, cleanupInBackground } = setup(t)
  const directory = path.join(root, 'tmp/my tools')
  fs.mkdirSync(directory)
  fs.symlinkSync(process.execPath, path.join(directory, 'mailpit'))
  const code = "require('net').createServer().listen(0, () => console.log('up'))"
  const mailpit = spawn(path.join(directory, 'mailpit'), ['-e', code], {
    cwd: worktree,
    stdio: ['ignore', 'pipe', 'inherit'],
  })
  t.after(() => mailpit.kill('SIGKILL'))
  await once(mailpit.stdout, 'data')

  await cleanupInBackground()
  assert.equal(mailpit.signalCode, null)
})

test('keeps storefront work saved while the servers were stopping', async (t) => {
  const { root, git, worktree, cleanupInBackground, left } = setup(t)
  const storefront = path.join(worktree, 'storefront')
  git('clone', '-q', '-b', 'main', path.join(root, 'tmp/origin.git'), storefront)
  const code = `
    process.on('SIGTERM', () => {
      const identity = ['-c', 'user.name=t', '-c', 'user.email=t@example.com']
      const args = [...identity, 'commit', '-q', '--allow-empty', '-m', 'late']
      require('child_process').execFileSync('git', args)
      process.exit()
    })
    require('net').createServer().listen(0, () => console.log('up'))`
  const server = spawn(process.execPath, ['-e', code], {
    cwd: storefront,
    env: testEnv,
    stdio: ['ignore', 'pipe', 'inherit'],
  })
  t.after(() => server.kill('SIGKILL'))
  await once(server.stdout, 'data')

  await assert.rejects(cleanupInBackground(), /changed during the cleanup/)
  assert.deepEqual(left(), { worktree: true, local: true, remote: true })
})

test('keeps a branch that got a commit between the last check and its removal', (t) => {
  const { cleanup, left, env } = setup(t)
  env.LATE_COMMIT = '1'
  const result = cleanup()
  assert.equal(result.status, 1)
  assert.match(result.stderr, /got a new commit/)
  assert.deepEqual(left(), { worktree: false, local: true, remote: true })
})

test('spares the other children of a listening process it runs under', (t) => {
  const { worktree, script, env, left } = setup(t)
  const agent = `
    const { spawn } = require('node:child_process')
    const sibling = spawn('sleep', ['30'])
    require('node:net').createServer().listen(0, () => {
      spawn(process.execPath, [process.argv[1]], { stdio: 'inherit' }).on('exit', (code) => {
        console.log(code === 0 && sibling.signalCode === null ? 'spared' : 'stopped')
        sibling.kill()
        process.exit()
      })
    })`
  const result = spawnSync(process.execPath, ['-e', agent, script], {
    cwd: worktree,
    encoding: 'utf8',
    env,
  })
  assert.match(result.stdout, /spared/, result.stderr)
  assert.deepEqual(left(), gone)
})

test('ignores local branches below the name of a branch that exists only on the remote', (t) => {
  const { root, git, cleanup, left } = setup(t)
  git('worktree', 'remove', path.join(root, 'tmp/worktree'))
  git('branch', '-qm', 'feature', 'feature/below')
  git('checkout', '-q', 'feature/below')
  git('-c', 'user.name=t', '-c', 'user.email=t@example.com', 'commit', '-qm', 'x', '--allow-empty')
  const result = cleanup(['feature'], root)
  assert.equal(result.status, 0, result.stderr)
  assert.equal(left().remote, false)
})

test('stops a server started through portless under the host name of the branch', async (t) => {
  const { root, write, cleanupInBackground } = setup(t)
  write('tmp/stubs/portless', "setInterval(() => {}, 1000); console.log('up')")
  const names = spawnSync(
    'bash',
    ['-c', 'source scripts/worktree/lib.sh; rails_name; WT_BRANCH=other rails_name'],
    {
      cwd: root,
      encoding: 'utf8',
      env: { ...testEnv, WT_BRANCH: 'feature' },
    },
  )
    .stdout.trim()
    .split('\n')
  const start = async (name: string) => {
    const args = [path.join(root, 'tmp/stubs/portless'), name, 'bin/dev']
    const server = spawn(process.execPath, args, {
      cwd: root,
      stdio: ['ignore', 'pipe', 'inherit'],
    })
    t.after(() => server.kill('SIGKILL'))
    await once(server.stdout, 'data')
    return server
  }
  const own = await start(names[0])
  const other = await start(names[1])
  const exited = once(own, 'exit')

  await cleanupInBackground()
  await exited
  assert.equal(other.signalCode, null)
})

test('refuses a branch whose pull request is open, closed or missing', (t) => {
  const { pull, answer, cleanup, refused } = setup(t)
  answer('pulls', [pull({ state: 'open', merged_at: null })])
  refused(cleanup(), /still open/)
  answer('pulls', [pull({ merged_at: null })])
  refused(cleanup(), /no merged pull request/)
  answer('pulls', [])
  refused(cleanup(), /no merged pull request/)
})

test('refuses work that exists only in the worktree', (t) => {
  const { worktree, commit, cleanup, refused } = setup(t)
  fs.writeFileSync(path.join(worktree, 'new.txt'), '')
  refused(cleanup(), /uncommitted changes/)
  fs.rmSync(path.join(worktree, 'new.txt'))
  commit('after the merge')
  refused(cleanup(), /the local branch has commits/)
})

test('refuses a remote branch that moved on after the merge', (t) => {
  const { git, commit, cleanup, refused } = setup(t)
  commit('after the merge')
  git('push', '-q', 'origin', 'feature')
  git('-C', 'tmp/worktree', 'reset', '-q', '--hard', 'HEAD~1')
  refused(cleanup(), /the remote branch has commits/)
})

test('accepts a local branch that is behind its merged pull request', (t) => {
  const { git, commit, pull, answer, cleanup, left } = setup(t)
  commit('pushed later')
  git('push', '-q', 'origin', 'feature', 'feature:refs/pull/1/head')
  answer('pulls', [pull()])
  git('-C', 'tmp/worktree', 'reset', '-q', '--hard', 'HEAD~1')
  assert.equal(cleanup().status, 0)
  assert.deepEqual(left(), gone)
})

test('refuses unpushed storefront work but not its rewritten lockfile', (t) => {
  const { root, git, worktree, cleanup, left, refused } = setup(t)
  const storefront = path.join(worktree, 'storefront')
  git('clone', '-q', '-b', 'main', path.join(root, 'tmp/origin.git'), storefront)
  fs.writeFileSync(path.join(storefront, 'page.tsx'), '')
  refused(cleanup(), /storefront has uncommitted changes/)
  git('-C', storefront, 'add', '-A')
  git('-C', storefront, '-c', 'user.name=t', '-c', 'user.email=t@example.com', 'commit', '-qm', 'x')
  refused(cleanup(), /storefront has commits that are not pushed/)
  git('-C', storefront, 'reset', '-q', '--hard', 'origin/main')
  fs.writeFileSync(path.join(storefront, 'pnpm-lock.yaml'), '')
  assert.equal(cleanup().status, 0)
  assert.deepEqual(left(), gone)
})

test('refuses storefront commits that only a local tag or a deleted remote branch holds', (t) => {
  const { root, git, worktree, pull, answer, cleanup, left, refused } = setup(t)
  const storefront = path.join(worktree, 'storefront')
  git('clone', '-q', '-b', 'main', path.join(root, 'tmp/origin.git'), storefront)
  const inStorefront = (...args: string[]) =>
    git('-C', storefront, '-c', 'user.name=t', '-c', 'user.email=t@example.com', ...args)

  inStorefront('commit', '-q', '--allow-empty', '-m', 'tagged')
  inStorefront('tag', '-a', 'v1', '-m', 'v1')
  inStorefront('reset', '-q', '--hard', 'origin/main')
  // A published tag that is only named after the commit does not contain it.
  const tagged = inStorefront('rev-parse', 'v1^{commit}').trim()
  inStorefront('push', '-q', 'origin', `main:refs/tags/${tagged}`)
  // Settings that make every fetch delete local tags.
  inStorefront('config', 'fetch.prune', 'true')
  inStorefront('config', 'fetch.pruneTags', 'true')
  refused(cleanup(), /not pushed/)
  inStorefront('push', '-q', 'origin', 'v1')

  inStorefront('checkout', '-q', '-b', 'page')
  inStorefront('commit', '-q', '--allow-empty', '-m', 'page')
  inStorefront('push', '-q', 'origin', 'page')
  inStorefront('config', 'remote.origin.skipFetchAll', 'true')
  git('-C', path.join(root, 'tmp/origin.git'), 'branch', '-qD', 'page')
  refused(cleanup(), /not pushed/)

  // The same on a second remote.
  git('init', '-q', '--bare', 'tmp/fork.git')
  inStorefront('remote', 'add', 'fork', path.join(root, 'tmp/fork.git'))
  inStorefront('push', '-q', 'fork', 'page')
  git('-C', path.join(root, 'tmp/fork.git'), 'branch', '-qD', 'page')
  refused(cleanup(), /not pushed/)

  inStorefront('remote', 'set-url', 'origin', path.join(root, 'tmp/missing.git'))
  refused(cleanup(), /could not be compared with its remotes/)
  inStorefront('remote', 'set-url', 'origin', path.join(root, 'tmp/origin.git'))

  // Merged as a squash, and its branch deleted.
  answer('by-commit', [pull()])
  const result = cleanup()
  assert.equal(result.status, 0, result.stderr)
  assert.deepEqual(left(), gone)
})

test('refuses to run in a worktree without a branch checked out', (t) => {
  const { git, cleanup, refused } = setup(t)
  git('-C', 'tmp/worktree', 'checkout', '-q', '--detach')
  refused(cleanup(['feature']), /has no branch checked out/)
})

test('refuses a branch that its worktree is halfway through rebasing', (t) => {
  const { root, git, cleanup, refused } = setup(t)
  const editor = ['-c', 'sequence.editor=echo break >', '-c', 'user.name=t', '-c', 'user.email=t@e']
  git('-C', 'tmp/worktree', ...editor, 'rebase', '-q', '-i', 'main')
  refused(cleanup(['--discard', 'feature'], root), /halfway through rebasing/)
})

test('--discard removes unmerged and uncommitted work', (t) => {
  const { worktree, answer, cleanup, left } = setup(t)
  answer('pulls', [])
  fs.writeFileSync(path.join(worktree, 'new.txt'), '')
  assert.equal(cleanup(['--discard']).status, 0)
  assert.deepEqual(left(), gone)
})

test('never removes the main checkout, main, or the base of an open pull request', (t) => {
  const { root, pull, answer, cleanup, refused } = setup(t)
  refused(cleanup(['--discard', 'main']), /name the feature branch/)
  refused(cleanup(['--discard'], root), /name the feature branch/)
  answer('based-on', [pull({ state: 'open', merged_at: null })])
  refused(cleanup(['--discard']), /merges into it/)
})

test('touches nothing when one of several branches is refused', (t) => {
  const { cleanup, refused } = setup(t)
  refused(cleanup(['feature', 'main']), /main: name the feature branch/)
})
