#!/usr/bin/env node
// Prints the spec files of one CI shard, one per line, as file arguments for
// `playwright test`. Playwright reads each argument as a regular expression,
// so every line is escaped and anchored to match its own file and no other.
//
// Shards are balanced by how long each spec took on CI, recorded in
// e2e/spec-timings.json. Playwright's own `--shard` gives every shard the same
// number of tests, and the product specs take much longer per test, so one
// shard ran up to twice as long as another. File size was closer, but still
// left the slowest shard about a fifth over the average. A spec with no
// recorded time (a new one, or a renamed one) is estimated from its size at
// the suite's average seconds per byte. Every runner sees the same files and
// timings, so the shards never overlap and never miss a spec.
//
// Usage: node e2e/shard.mjs <shard> <total>
import fs from 'node:fs'
import path from 'node:path'

const [shard, total] = process.argv.slice(2).map(Number)
if (!(Number.isInteger(total) && Number.isInteger(shard) && shard >= 1 && shard <= total)) {
  console.error('Usage: node e2e/shard.mjs <shard> <total>, with 1 <= shard <= total')
  process.exit(1)
}

// The same files playwright.config.ts runs: every spec but `first-run/`.
const dir = import.meta.dirname
const specs = fs
  .readdirSync(dir, { recursive: true })
  .map((file) => file.split(path.sep).join('/'))
  .filter((file) => /\.(spec|test)\.[cm]?[jt]sx?$/.test(file) && !file.startsWith('first-run/'))
  .map((file) => ({ file, size: fs.statSync(path.join(dir, file)).size }))

const timings = JSON.parse(fs.readFileSync(path.join(dir, 'spec-timings.json'), 'utf8'))
const timed = specs.filter(({ file }) => timings[file] > 0)
const secondsPerByte =
  timed.reduce((sum, { file }) => sum + timings[file], 0) /
  Math.max(
    timed.reduce((sum, { size }) => sum + size, 0),
    1,
  )

const weighted = specs
  .map(({ file, size }) => ({
    file,
    weight: timings[file] > 0 ? timings[file] : size * secondsPerByte || size,
  }))
  .sort((a, b) => b.weight - a.weight || (a.file < b.file ? -1 : 1))

// Longest first, each into the lightest shard so far.
const shards = Array.from({ length: total }, () => ({ weight: 0, files: [] }))
for (const spec of weighted) {
  const lightest = shards.reduce((a, b) => (b.weight < a.weight ? b : a))
  lightest.weight += spec.weight
  lightest.files.push(spec.file)
}

// With no file arguments Playwright runs the whole suite, so never print none.
const { files } = shards[shard - 1]
if (files.length === 0) {
  console.error(`Shard ${shard} of ${total} has no spec files`)
  process.exit(1)
}

const escapeRegExp = (file) => file.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
console.log(
  files
    .sort()
    .map((file) => `/e2e/${escapeRegExp(file)}$`)
    .join('\n'),
)
