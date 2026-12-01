// Prints the GitHub release notes of a Spree version, read from its section of
// the root CHANGELOG.md, which `/release` writes in the release commit.
//
//   node scripts/release/changelog.mjs [version] > tmp/release-notes-<version>.md
//
// The version defaults to Spree::VERSION. A section runs from its
// `## <version> (<YYYY-MM-DD>)` heading to the next version heading. The notes
// are the same text one heading level up, under a `# Spree <version>` title.
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import { gemVersion } from '../version-packages.mjs'
import { repoRoot } from './lib.mjs'

/**
 * @param {string} version gem spelling, such as `6.0.8` or `6.1.0.rc1`
 * @returns {string}
 */
export function releaseNotes(version) {
  const changelog = fs.readFileSync(path.join(repoRoot, 'CHANGELOG.md'), 'utf8')
  const lines = []
  let inSection = false
  // The opening fence of the code block a line is in, by CommonMark's rules:
  // a backtick fence has no backtick after it (that is inline code), and only
  // the same character, at least as long and followed by nothing but spaces,
  // closes the block, so a longer fence can hold a shorter one.
  let fence = null
  for (const line of changelog.split(/\r?\n/)) {
    const [, marker, rest] = line.match(/^ {0,3}(`{3,}|~{3,})(.*)$/) ?? []
    if (fence) {
      if (marker?.startsWith(fence) && /^[ \t]*$/.test(rest)) fence = null
    } else if (marker && !(marker[0] === '`' && rest.includes('`'))) {
      fence = marker
    } else if (line.startsWith('## ')) {
      if (inSection) break
      inSection = line.match(/^## (\S+) \(\d{4}-\d{2}-\d{2}\)\s*$/)?.[1] === version
      continue
    }
    if (inSection) lines.push(fence ? line : line.replace(/^#(#{2,} )/, '$1'))
  }
  const notes = lines.join('\n').trim()
  if (!/\*\*Full Changelog:\*\* \S+$/.test(notes)) {
    throw new Error(
      `CHANGELOG.md has no "## ${version} (<YYYY-MM-DD>)" section that ends with the **Full Changelog:** line.`,
    )
  }
  return `# Spree ${version}\n\n${notes}`
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  process.stdout.write(`${releaseNotes(process.argv[2] ?? gemVersion())}\n`)
}
