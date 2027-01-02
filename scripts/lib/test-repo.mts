// A throwaway git repository for the script tests: the files given are
// committed on main, and a feature branch is checked out.
import { execFileSync } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import type { TestContext } from 'node:test'

// Git sets GIT_DIR and the like for its hooks, and they win over the working
// directory: with them, a test would write to the repository it runs from.
export const testEnv = Object.fromEntries(
  Object.entries(process.env).filter(([name]) => !/^(GIT_|SPREE_TEST_BASE$)/.test(name)),
)

export function testRepo(t: TestContext, files: Record<string, string>) {
  const root = fs.realpathSync(fs.mkdtempSync(path.join(os.tmpdir(), 'spree-scripts-')))
  t.after(() => fs.rmSync(root, { recursive: true, force: true }))

  const git = (...args: string[]) =>
    execFileSync('git', args, { cwd: root, encoding: 'utf8', env: testEnv })
  const write = (file: string, content: string, mode?: number) => {
    fs.mkdirSync(path.dirname(path.join(root, file)), { recursive: true })
    fs.writeFileSync(path.join(root, file), content, { mode })
  }
  const commit = () => {
    git('add', '-A')
    git('-c', 'user.name=t', '-c', 'user.email=t@example.com', 'commit', '-qm', 'change')
  }

  git('init', '-q', '-b', 'main')
  git('config', 'core.hooksPath', '/dev/null')
  git('config', 'commit.gpgsign', 'false')
  for (const [file, content] of Object.entries(files)) write(file, content)
  commit()
  git('checkout', '-qb', 'feature')
  return { root, git, write, commit }
}
