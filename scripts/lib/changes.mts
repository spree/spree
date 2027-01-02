// What this branch changed, committed or not. Shared by scripts/test/changed
// and scripts/lint/rubocop, so both compare against the same base.
//
// Only Node's own modules: these scripts must run before `pnpm install`.
import { spawnSync } from 'node:child_process'

const MAX_BUFFER = 1024 * 1024 * 1024

// Arguments go to git directly, never through a shell: file names are untrusted.
export function git(root: string, ...args: string[]): string {
  return gitResult(root, args).stdout
}

function gitResult(cwd: string, args: string[]) {
  const { stdout, status, error } = spawnSync('git', args, {
    cwd,
    encoding: 'utf8',
    maxBuffer: MAX_BUFFER,
    stdio: ['ignore', 'pipe', 'ignore'],
  })
  if (error) throw error
  return { stdout, ok: status === 0 }
}

function mustGit(root: string, ...args: string[]): string {
  const { stdout, ok } = gitResult(root, args)
  if (!ok) throw new Error(`git ${args.join(' ')} failed in ${root}`)
  return stdout
}

const paths = (output: string) => output.split('\0').filter(Boolean)

export function repoRoot(from: string): string {
  return mustGit(from, 'rev-parse', '--show-toplevel').trim()
}

// origin/main comes first because the local main is often behind it.
export function mergeBase(root: string, refs = ['origin/main', 'main']): string | undefined {
  for (const ref of refs) {
    const { stdout, ok } = gitResult(root, ['merge-base', 'HEAD', ref])
    if (ok) return stdout.trim()
  }
}

// Paths from the repository root, deleted files included.
export function changedFiles(root: string, base: string): string[] {
  const tracked = mustGit(root, 'diff', '-z', '--name-only', base)
  const untracked = mustGit(root, 'ls-files', '-z', '--others', '--exclude-standard')
  return [...new Set([...paths(tracked), ...paths(untracked)])]
}

// The line numbers each file added or changed; null means the whole file is new.
export function changedLines(
  root: string,
  base: string,
  files: string[],
): Map<string, Set<number> | null> {
  // A renamed file is diffed against its old path, so it isn't treated as new.
  const renamedFrom = new Map<string, string>()
  const renames = paths(mustGit(root, 'diff', '-z', '--name-status', '-M', '--diff-filter=R', base))
  for (let i = 0; i < renames.length; i += 3) renamedFrom.set(renames[i + 2], renames[i + 1])

  return new Map(
    files.map((file) => {
      const previous = renamedFrom.get(file) ?? file
      if (!gitResult(root, ['cat-file', '-e', `${base}:${previous}`]).ok) return [file, null]

      const lines = new Set<number>()
      const diff = mustGit(root, 'diff', '-U0', '-M', '--no-ext-diff', base, '--', previous, file)
      for (const [, start, count] of diff.matchAll(/^@@ -\S+ \+(\d+)(?:,(\d+))? @@/gm)) {
        for (let i = 0; i < Number(count ?? 1); i++) lines.add(Number(start) + i)
      }
      return [file, lines]
    }),
  )
}
