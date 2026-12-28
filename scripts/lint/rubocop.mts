// RuboCop for the Spree gems, configured by spree/.rubocop.yml. Only lines this
// branch added or changed count, so existing code is never flagged or rewritten.
//
//   scripts/lint/rubocop                 Ruby files this branch changed against main,
//                                        committed or not
//   scripts/lint/rubocop FILE...         only these files (others are skipped)
//   scripts/lint/rubocop --fix [FILE...] same, first autocorrecting files that are
//                                        new on this branch (existing files are
//                                        never rewritten as a whole)
//
// Exits 0 when there is nothing to report, 1 on offenses, 3 when RuboCop is not
// installed for spree/.
import { type SpawnSyncOptions, spawnSync } from 'node:child_process'
import fs from 'node:fs'
import path from 'node:path'
import { changedFiles, changedLines, mergeBase, repoRoot } from '../lib/changes.mts'

interface Report {
  files: {
    path: string
    offenses: {
      cop_name: string
      message: string
      correctable: boolean
      location: { start_line: number; start_column: number; last_line: number }
    }[]
  }[]
}

const root = repoRoot(import.meta.dirname)
const args = process.argv.slice(2)
const fix = args.includes('--fix')
const named = args.filter((arg) => arg !== '--fix')
const base = mergeBase(root) ?? 'HEAD'

const candidates =
  named.length > 0
    ? named.map((file) => path.relative(root, path.resolve(root, file)))
    : changedFiles(root, base)
const rubyFile = /^spree\/(.*\.(rb|rake|gemspec)|(.*\/)?(Gemfile|Rakefile))$/
const files = [...new Set(candidates)].filter(
  (file) =>
    rubyFile.test(file) && fs.statSync(path.join(root, file), { throwIfNoEntry: false })?.isFile(),
)
if (files.length === 0) process.exit()

const changed = changedLines(root, base, files)
for (const [file, lines] of changed) if (lines?.size === 0) changed.delete(file)
if (changed.size === 0) process.exit()

// bundle exec needs the gems' bin dir.
const bindir = spawnSync('ruby', ['-e', 'print Gem.bindir'], { encoding: 'utf8' }).stdout
const options = {
  cwd: path.join(root, 'spree'),
  env: {
    ...process.env,
    PATH: [bindir, process.env.PATH].filter(Boolean).join(path.delimiter),
  },
  maxBuffer: 1024 * 1024 * 1024,
} satisfies SpawnSyncOptions
const bundleExec = (...command: string[]) =>
  spawnSync('bundle', ['exec', ...command], { ...options, encoding: 'utf8' })
const rubocop = (...command: string[]) => bundleExec('rubocop', '--force-exclusion', ...command)

if (bundleExec('ruby', '-e', 'require "rubocop"').status !== 0) {
  console.error('RuboCop is not installed for spree/. Run: (cd spree && bundle install)')
  process.exit(3)
}

// Absolute paths, so a file named like an option (`--require=x.rb`) stays a path.
const absolute = (file: string) => path.join(root, file)
const newFiles = [...changed].filter(([, lines]) => lines === null).map(([file]) => file)
if (fix && newFiles.length > 0) {
  rubocop('--autocorrect', '--format', 'quiet', ...newFiles.map(absolute))
}

const result = rubocop('--format', 'json', ...[...changed.keys()].map(absolute))
// Exit 1 means offenses (maybe only on unchanged lines); anything else is a crash or bad config.
if (result.status !== 0 && result.status !== 1) {
  console.error(result.stderr || result.error?.message)
  process.exit(1)
}

const offenses = (JSON.parse(result.stdout) as Report).files.flatMap((report) => {
  const file = `spree/${report.path}`
  const lines = changed.get(file)
  return report.offenses
    .filter(({ location }) => {
      if (!lines) return true
      for (let line = location.start_line; line <= location.last_line; line++) {
        if (lines.has(line)) return true
      }
      return false
    })
    .map(({ location, cop_name, message, correctable }) => {
      const note = correctable ? ' [Correctable]' : ''
      return `${file}:${location.start_line}:${location.start_column}: ${cop_name}: ${message}${note}`
    })
})

if (offenses.length > 0) {
  console.log(offenses.join('\n'))
  console.log(`\n${offenses.length} RuboCop offense(s) on lines this branch added or changed.`)
  process.exitCode = 1
}
