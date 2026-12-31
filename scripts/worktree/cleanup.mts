// Removes everything a finished branch leaves behind: its running dev servers,
// databases, worktree, local branch and remote branch.
//
//   node scripts/worktree/cleanup.mts                 # the current branch
//   node scripts/worktree/cleanup.mts feat/a feat/b   # several branches
//   node scripts/worktree/cleanup.mts --discard feat/a  # also unmerged or uncommitted work
//
// Nothing is touched until every branch passes the checks: its pull request is
// merged and no work exists only in the worktree or on the branches.
// --discard skips those checks. The main checkout and `main` are never removed.
import { execFileSync, spawnSync } from 'node:child_process'
import fs from 'node:fs'
import path from 'node:path'
import { parseArgs } from 'node:util'

type PullRequest = {
  number: number
  state: 'open' | 'closed'
  merged_at: string | null
  html_url: string
  head: { sha: string }
}
type Target = { branch: string; worktree?: string; remoteSha?: string }

const { values, positionals } = parseArgs({
  options: { discard: { type: 'boolean', default: false } },
  allowPositionals: true,
})

const run = (cwd: string, command: string, ...args: string[]) =>
  execFileSync(command, args, {
    cwd,
    encoding: 'utf8',
    maxBuffer: 64 * 1024 * 1024,
    stdio: ['ignore', 'pipe', 'inherit'],
  })
const succeeds = (cwd: string, command: string, ...args: string[]) =>
  spawnSync(command, args, { cwd, stdio: 'ignore' }).status === 0
const lines = (output: string) => output.split('\n').filter(Boolean)

const worktrees = run(process.cwd(), 'git', 'worktree', 'list', '--porcelain')
  .split('\n\n')
  .filter(Boolean)
  .map((entry) => ({
    path: entry.match(/^worktree (.+)$/m)?.[1] ?? '',
    branch: entry.match(/^branch refs\/heads\/(.+)$/m)?.[1],
  }))
// Git lists the main checkout first. Every command runs from there, because the
// current directory may be the worktree being removed.
const primary = worktrees[0].path

function pullRequests(query: string): PullRequest[] {
  const endpoint = `repos/{owner}/{repo}/pulls?per_page=100&${query}`
  return JSON.parse(run(primary, 'gh', 'api', endpoint))
}

function findTarget(branch: string): Target {
  const remote = run(primary, 'git', 'ls-remote', 'origin', `refs/heads/${branch}`)
  return {
    branch,
    worktree: worktrees.find((worktree) => worktree.branch === branch)?.path,
    remoteSha: remote.split('\t')[0] || undefined,
  }
}

// Reasons that hold even with --discard.
function refusals({ branch, worktree }: Target): string[] {
  if (branch === 'main' || branch === 'HEAD') return ['name the feature branch to remove']
  if (worktree === primary) return ['it is checked out in the main checkout, not in a worktree']
  const rebasing = worktrees.find((other) => !other.branch && rebasedBranch(other.path) === branch)
  if (rebasing) return [`${rebasing.path} is halfway through rebasing it`]
  // GitHub closes a pull request when the branch it merges into is deleted.
  return pullRequests(`state=open&base=${encodeURIComponent(branch)}`).map(
    (pr) => `an open pull request merges into it: ${pr.html_url}`,
  )
}

// Git lists a worktree without its branch until the rebase ends.
function rebasedBranch(worktree: string): string | undefined {
  if (!fs.existsSync(worktree)) return
  const gitDir = run(worktree, 'git', 'rev-parse', '--absolute-git-dir').trim()
  for (const state of ['rebase-merge', 'rebase-apply']) {
    const file = path.join(gitDir, state, 'head-name')
    if (fs.existsSync(file)) return fs.readFileSync(file, 'utf8').trim().replace('refs/heads/', '')
  }
}

function localSha(branch: string): string | undefined {
  const args = ['rev-parse', '--verify', '--quiet', `refs/heads/${branch}`]
  return spawnSync('git', args, { cwd: primary, encoding: 'utf8' }).stdout.trim() || undefined
}

// Work that would be lost.
function looseEnds({ branch, worktree, remoteSha }: Target): string[] {
  const found: string[] = []
  const prs = pullRequests(`state=all&head={owner}:${encodeURIComponent(branch)}`)
  const open = prs.find((pr) => pr.state === 'open')
  const merged = prs.filter((pr) => pr.merged_at)

  if (open) found.push(`its pull request is still open: ${open.html_url}`)
  else if (merged.length === 0) found.push('it has no merged pull request')
  else {
    for (const [name, sha] of [
      ['the local branch', localSha(branch)],
      ['the remote branch', remoteSha],
    ]) {
      if (sha && !merged.some((pr) => wasMerged(sha, pr)))
        found.push(`${name} has commits its merged pull request does not`)
    }
  }

  if (worktree) {
    if (run(worktree, 'git', 'status', '--porcelain').trim())
      found.push(`${worktree} has uncommitted changes`)
    found.push(...storefrontLooseEnds(path.join(worktree, 'storefront')))
  }
  return found
}

// Compared with the pull request's last commit, not with main: a squash merge
// puts none of the branch's own commits on main.
function wasMerged(sha: string, pr: PullRequest): boolean {
  if (sha === pr.head.sha) return true
  succeeds(primary, 'git', 'fetch', '--quiet', 'origin', `refs/pull/${pr.number}/head`)
  return succeeds(primary, 'git', 'merge-base', '--is-ancestor', sha, pr.head.sha)
}

// storefront/ is a repository of its own that git ignores here, so removing the
// worktree would delete its work without a warning.
function storefrontLooseEnds(storefront: string): string[] {
  if (!fs.existsSync(path.join(storefront, '.git'))) return []
  const found: string[] = []
  // Starting the storefront always rewrites its lockfile.
  const changes = run(storefront, 'git', 'status', '--porcelain', '--', '.', ':!pnpm-lock.yaml')
  if (changes.trim()) found.push(`${storefront} has uncommitted changes`)
  const unpushed = unpushedCommits(storefront)
  if (!unpushed) found.push(`${storefront} could not be compared with its remotes`)
  else if (unpushed.length > 0) found.push(`${storefront} has commits that are not pushed`)
  if (run(storefront, 'git', 'stash', 'list').trim())
    found.push(`${storefront} has stashed changes`)
  return found
}

// Compared with the branches and tags that each remote lists now: a tracking ref
// can outlive its branch. Git's settings can make a fetch delete or move local
// branches and tags, so it does not prune, and the commits are read before it.
function unpushedCommits(repo: string): string[] | undefined {
  const tips = lines(run(repo, 'git', 'rev-list', '--no-walk', 'HEAD', '--branches', '--tags'))
  const published: string[] = []
  for (const remote of lines(run(repo, 'git', 'remote'))) {
    if (!succeeds(repo, 'git', 'fetch', '--quiet', '--no-prune', remote)) return undefined
    const refs = lines(run(repo, 'git', 'ls-remote', '--heads', '--tags', remote))
    published.push(...refs.map((ref) => ref.split('\t')[0]))
  }
  const isPublished = (tip: string) =>
    !run(
      repo,
      'git',
      'rev-list',
      '--ignore-missing',
      '--max-count=1',
      tip,
      '--not',
      ...published,
    ).trim()
  return tips.filter((tip) => !isPublished(tip) && !isInMergedPullRequest(repo, tip))
}

// A squash merge followed by deleting the branch leaves its commits on no remote
// branch. gh reads the repository from the directory it runs in, and fails for a
// commit GitHub does not have.
function isInMergedPullRequest(repo: string, sha: string): boolean {
  const args = ['api', `repos/{owner}/{repo}/commits/${sha}/pulls`]
  const { status, stdout } = spawnSync('gh', args, { cwd: repo, encoding: 'utf8' })
  return status === 0 && JSON.parse(stdout).some((pr: PullRequest) => pr.merged_at)
}

// The branch's dev servers and everything they started: the ones portless runs
// under this worktree's host names, and any process listening on a port from
// inside the worktree. Never this process or the ones it runs under.
function devServers({ branch, worktree }: Target): number[] {
  // -ww: macOS otherwise cuts long commands, and the host name with them.
  const list = run(primary, 'ps', '-axww', '-o', 'pid=,ppid=,command=')
  const processes = lines(list).map((line) => {
    const [, pid, parent, command] = line.match(/^\s*(\d+)\s+(\d+)\s+(.*)$/) ?? []
    return {
      pid: Number(pid),
      parent: Number(parent),
      command,
      words: (command ?? '').split(/\s+/),
    }
  })

  const hosts = lines(
    execFileSync(
      'bash',
      [
        '-c',
        'source scripts/worktree/lib.sh; rails_name; dashboard_name; seller_name; storefront_name',
      ],
      { cwd: primary, encoding: 'utf8', env: { ...process.env, WT_BRANCH: branch } },
    ),
  )
  const found = new Set(
    processes
      .filter(({ words }) => words.some(isPortless))
      .filter(({ words }) => words.some((word) => hosts.includes(word)))
      .map(({ pid }) => pid),
  )
  if (worktree) for (const pid of listeningIn(worktree)) found.add(pid)

  // Before the children are added: an editor or agent this runs under may listen
  // on a port too, and its other children are not dev servers.
  for (let pid: number | undefined = process.pid; pid; ) {
    found.delete(pid)
    pid = processes.find((candidate) => candidate.pid === pid)?.parent
  }

  // A Set also visits what is added while looping, so this reaches every level.
  for (const pid of found)
    for (const child of processes) if (child.parent === pid) found.add(child.pid)

  for (const { pid, command, words } of processes)
    if (isShared(command ?? '', words)) found.delete(pid)
  return [...found]
}

// The installed command or the script it points to.
const isPortless = (word: string) => /(^|\/)portless(\/dist\/cli\.js)?$/.test(word)

// Every worktree uses the same portless proxy and Mailpit. They keep the
// directory they were first started from, which may be this worktree.
function isShared(command: string, words: string[]): boolean {
  const script = words.findIndex(isPortless)
  // Matched in the whole command, because its path may contain spaces.
  return (script >= 0 && words[script + 1] === 'proxy') || /^(\/.*\/)?mailpit(\s|$)/.test(command)
}

function listeningIn(directory: string): number[] {
  // lsof exits 1 when nothing matches, so its status is not checked.
  const lsof = (...args: string[]) => {
    const { stdout, error } = spawnSync('lsof', ['-nP', ...args], { encoding: 'utf8' })
    if (error) throw error
    return lines(stdout)
  }
  const listening = lsof('-iTCP', '-sTCP:LISTEN', '-Fp')
    .filter((line) => line.startsWith('p'))
    .map((line) => line.slice(1))
  if (listening.length === 0) return []

  const found: number[] = []
  let pid = 0
  for (const line of lsof('-a', '-p', listening.join(','), '-d', 'cwd', '-Fpn')) {
    if (line.startsWith('p')) pid = Number(line.slice(1))
    const cwd = line.startsWith('n') ? line.slice(1) : ''
    if (cwd === directory || cwd.startsWith(`${directory}/`)) found.push(pid)
  }
  return found
}

function signal(pid: number, name: NodeJS.Signals | 0): boolean {
  try {
    return process.kill(pid, name)
  } catch {
    return false
  }
}

async function stop(pids: number[]) {
  for (const pid of pids) signal(pid, 'SIGTERM')
  const deadline = Date.now() + 10_000
  while (pids.some((pid) => signal(pid, 0)) && Date.now() < deadline)
    await new Promise((resolve) => setTimeout(resolve, 100))
  for (const pid of pids) signal(pid, 'SIGKILL')
}

async function remove(target: Target) {
  const { branch, worktree, remoteSha } = target
  const show = (command: string, ...args: string[]) =>
    execFileSync(command, args, { cwd: primary, stdio: ['ignore', 'inherit', 'inherit'] })

  const servers = devServers(target)
  console.log(`▸ Stopping ${servers.length} dev server processes`)
  await stop(servers)

  // Again, for work added since the first check: earlier branches take a while.
  const checkedSha = localSha(branch)
  const reasons = values.discard ? [] : looseEnds(target)
  if (reasons.length > 0) {
    for (const reason of reasons) console.error(`${branch}: ${reason}`)
    console.error(`${branch} changed during the cleanup and was kept.`)
    process.exit(1)
  }

  if (worktree) {
    console.log('▸ Removing the worktree')
    const force = values.discard ? ['--force'] : []
    const options = ['--foreground', '--yes', '--no-delete-branch', ...force]
    show('wt', '-C', primary, 'remove', ...options, branch)
  }
  if (checkedSha) {
    console.log('▸ Deleting the local branch')
    // Without its worktree nothing commits to the branch any more.
    if (localSha(branch) !== checkedSha) {
      console.error(`${branch} got a new commit during the cleanup and was kept.`)
      process.exit(1)
    }
    // -D: git cannot recognize a squash merge; the checks above can.
    show('git', 'branch', '--quiet', '-D', branch)
  }

  // The post-remove hook normally did this already. Its failure would go
  // unnoticed, and a branch without a worktree never runs it.
  show(path.join(primary, 'scripts/worktree/teardown.sh'), branch)

  if (remoteSha) {
    console.log('▸ Deleting the remote branch')
    // The lease refuses the deletion if someone pushed since the checks.
    const lease = `--force-with-lease=refs/heads/${branch}:${remoteSha}`
    show('git', 'push', '--quiet', '--no-verify', lease, 'origin', `:refs/heads/${branch}`)
  }
}

// Git names no branch for a worktree with a detached HEAD, so the branch it was
// made for would be removed without it.
const current = run(process.cwd(), 'git', 'rev-parse', '--show-toplevel').trim()
if (current !== primary && !worktrees.some(({ path, branch }) => path === current && branch)) {
  console.error(`${current} has no branch checked out. Nothing was removed.`)
  process.exit(1)
}

const branches = positionals.length
  ? [...new Set(positionals)]
  : [run(process.cwd(), 'git', 'rev-parse', '--abbrev-ref', 'HEAD').trim()]
const targets = branches.map(findTarget)

let blocked = false
for (const target of targets) {
  let reasons = refusals(target)
  if (reasons.length === 0 && !values.discard) reasons = looseEnds(target)
  for (const reason of reasons) console.error(`${target.branch}: ${reason}`)
  if (reasons.length > 0) blocked = true
}
if (blocked) {
  console.error('Nothing was removed.')
  process.exit(1)
}

for (const target of targets) {
  console.log(`Cleaning up ${target.branch}`)
  await remove(target)
}
console.log('✓ Done')
