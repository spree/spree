#!/usr/bin/env node
// Prints the seconds each spec file took, from Playwright JSON reports. CI
// prints this after every E2E shard, so the lists of one run show where the
// suite's time goes.
//
// With --write it also records those times in e2e/spec-timings.json, which
// e2e/shard.mjs balances the CI shards by. Every shard uploads its report as
// an `e2e-timings-shard-<n>` artifact; to refresh the file from a green run:
//
//   gh run download <run-id> --repo spree/spree --pattern 'e2e-timings-*' --dir /tmp/e2e-timings
//   node e2e/spec-timings.mjs --write /tmp/e2e-timings/*/report.json
//
// Usage: node e2e/spec-timings.mjs [--write] <report.json>...
import fs from 'node:fs'
import path from 'node:path'

const args = process.argv.slice(2)
const write = args.includes('--write')
const reports = args.filter((arg) => arg !== '--write')

const seconds = new Map()

// A retried test counts once, by its last attempt.
const visit = (suite, file) => {
  for (const spec of suite.specs ?? []) {
    for (const test of spec.tests) {
      const duration = test.results.at(-1)?.duration ?? 0
      seconds.set(file, (seconds.get(file) ?? 0) + duration / 1000)
    }
  }
  for (const child of suite.suites ?? []) visit(child, file)
}

for (const report of reports) {
  // A run that stopped before its tests leaves no report; say so, don't fail.
  if (!fs.existsSync(report)) {
    console.log(`No report at ${report}`)
    continue
  }
  for (const suite of JSON.parse(fs.readFileSync(report, 'utf8')).suites) visit(suite, suite.file)
}

for (const [file, total] of [...seconds].sort()) {
  console.log(`${String(Math.round(total)).padStart(5)}  ${file}`)
}

if (write) {
  const dir = import.meta.dirname
  const timingsFile = path.join(dir, 'spec-timings.json')
  const timings = JSON.parse(fs.readFileSync(timingsFile, 'utf8'))
  for (const [file, total] of seconds) timings[file] = Math.max(Math.round(total), 1)
  // Drop the specs that have since been deleted or renamed.
  const kept = Object.keys(timings)
    .filter((file) => fs.existsSync(path.join(dir, file)))
    .sort()
  fs.writeFileSync(
    timingsFile,
    `${JSON.stringify(Object.fromEntries(kept.map((file) => [file, timings[file]])), null, 2)}\n`,
  )
  console.log(`Recorded ${seconds.size} specs in ${path.relative(process.cwd(), timingsFile)}`)
}
