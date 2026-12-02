import fs from 'node:fs'
import path from 'node:path'
import { type Command, InvalidArgumentError } from 'commander'
import pc from 'picocolors'

export const ONLINE_DOCS = [
  {
    url: 'https://spreecommerce.org/docs/llms.txt',
    about: 'every docs page, linked as Markdown',
  },
  {
    url: 'https://spreecommerce.org/docs/developer/upgrades/spree-6-vs-older-versions',
    about: 'Spree 6 compared with Spree 4 and 5',
  },
] as const

const DEFAULT_LIMIT = 10

// Docs pages are tens of kilobytes; anything far larger is not a page.
const MAX_PAGE_BYTES = 2 * 1024 * 1024

export interface LocalDocs {
  /** Absolute path to the package's `dist/` folder. */
  path: string
  version: string
}

export interface DocsMatch {
  /** Relative to `LocalDocs.path`. */
  path: string
  title: string
  /** The heading of the section the excerpt comes from; null before the first heading. */
  heading: string | null
  excerpt: string
}

interface Section {
  heading: string | null
  lines: string[]
}

interface Page {
  path: string
  title: string
  description: string
  sections: Section[]
}

export function registerDocsCommand(program: Command): void {
  program
    .command('docs [query...]')
    .description('Search the Spree docs installed with this project (@spree/docs)')
    .option('--limit <n>', `most matches to print (default ${DEFAULT_LIMIT})`, parseLimit)
    .option('--json', 'print JSON')
    .addHelpText(
      'after',
      [
        '',
        'Without a query, prints where the docs are and their sections. With one, every word',
        'must appear in a page; pages whose title or headings match come first. Offline: it',
        'searches the docs for the Spree version this project installed. The Spree docs MCP',
        'server (`spree add ai`) searches the latest published docs.',
        '',
        'JSON without a query: { docs: { path, version } | null, sections: [{ name, contents }], online }',
        'JSON with one:        { docs, query, results: [{ path, title, heading, excerpt }] }',
        'Result paths are relative to docs.path.',
        '',
        'Exit codes: 0 found, 1 no match or @spree/docs not installed, 2 usage error.',
        '',
        'Examples:',
        '  spree docs',
        '  spree docs price list',
        '  spree docs order.placed --limit 5 --json',
      ].join('\n'),
    )
    .action((words: string[], flags: { limit?: number; json?: boolean }) => {
      const cwd = process.cwd()
      const docs = findLocalDocs(cwd)
      const query = words.join(' ').trim()

      if (!docs) {
        process.exitCode = 1
        if (flags.json) {
          printJson(query ? { docs: null, query, results: [] } : noQueryJson(null))
          return
        }
        printMissing()
        return
      }

      if (!query) {
        if (flags.json) {
          printJson(noQueryJson(docs))
          return
        }
        printOverview(docs, cwd)
        return
      }

      const results = searchDocs(docs.path, query, flags.limit ?? DEFAULT_LIMIT)
      if (results.length === 0) process.exitCode = 1

      if (flags.json) {
        printJson({ docs, query, results })
        return
      }
      if (results.length === 0) {
        process.stderr.write(`No pages match "${query}". Try fewer or different words.\n`)
        return
      }
      for (const result of results) {
        const where = result.heading ? `${result.title} › ${result.heading}` : result.title
        console.log(pc.bold(plain(path.relative(cwd, path.join(docs.path, result.path)))))
        console.log(`  ${where}`)
        if (result.excerpt) console.log(`  ${pc.dim(result.excerpt)}`)
        console.log('')
      }
    })
}

function parseLimit(value: string): number {
  const limit = Number(value)
  if (!Number.isInteger(limit) || limit < 1) {
    throw new InvalidArgumentError(`must be a positive whole number, got "${value}"`)
  }
  return limit
}

function printJson(value: unknown): void {
  console.log(JSON.stringify(value, null, 2))
}

function noQueryJson(docs: LocalDocs | null) {
  return {
    docs,
    sections: docs ? docsSections(docs.path) : [],
    online: ONLINE_DOCS.map(({ url }) => url),
  }
}

/**
 * Finds `@spree/docs` the way Node resolves a package: in `node_modules`
 * of `cwd` or the nearest folder above it. That covers the project root,
 * `server/` and `apps/*` alike.
 */
export function findLocalDocs(cwd: string): LocalDocs | null {
  let dir = path.resolve(cwd)
  while (true) {
    const pkgDir = path.join(dir, 'node_modules', '@spree', 'docs')
    const dist = path.join(pkgDir, 'dist')
    if (fs.existsSync(dist)) {
      let version = 'unknown'
      try {
        version = JSON.parse(fs.readFileSync(path.join(pkgDir, 'package.json'), 'utf-8')).version
      } catch {
        // A package without a readable manifest still has docs to search.
      }
      return { path: dist, version }
    }
    const parent = path.dirname(dir)
    if (parent === dir) return null
    dir = parent
  }
}

/** Top-level folders and files, each folder with its subfolders and OpenAPI specs. */
export function docsSections(dist: string): { name: string; contents: string[] }[] {
  return entries(dist).map((entry) => {
    if (entry.isDirectory()) {
      const contents = entries(path.join(dist, entry.name))
        .filter((child) => child.isDirectory() || child.name.endsWith('.yaml'))
        .map((child) => (child.isDirectory() ? `${child.name}/` : child.name))
      return { name: `${entry.name}/`, contents }
    }
    return { name: entry.name, contents: [] }
  })
}

function entries(dir: string): fs.Dirent[] {
  return fs
    .readdirSync(dir, { withFileTypes: true })
    .filter((entry) => !entry.name.startsWith('.'))
    .sort(
      (a, b) => Number(b.isDirectory()) - Number(a.isDirectory()) || a.name.localeCompare(b.name),
    )
}

function printOverview(docs: LocalDocs, cwd: string): void {
  console.log(
    `Spree docs for this project: ${pc.bold(plain(path.relative(cwd, docs.path)) || '.')} (@spree/docs ${plain(docs.version)})`,
  )
  console.log('')
  console.log('Sections:')
  for (const { name, contents } of docsSections(docs.path)) {
    console.log(plain(`  ${name.padEnd(16)}${contents.join(' ')}`.trimEnd()))
  }
  console.log('')
  console.log(`Search them: ${pc.bold('spree docs <words>')}, e.g. spree docs price list`)
  console.log('')
  printOnline()
}

function printMissing(): void {
  process.stderr.write(
    [
      '@spree/docs is not installed here, so there are no local docs to search.',
      'Add it in the project root with `npm install @spree/docs` (or `pnpm add` / `yarn add`),',
      "at the same major version as the project's Spree.",
      '',
      '',
    ].join('\n'),
  )
  printOnline()
}

function printOnline(): void {
  console.log('Online (the latest published docs, which can be ahead of this project):')
  for (const { url, about } of ONLINE_DOCS) {
    console.log(`  ${url}`)
    console.log(`    ${pc.dim(about)}`)
  }
  console.log('  Add .md to any docs page URL to get the page as Markdown.')
}

/**
 * Case-insensitive search over every Markdown page. A page matches when it
 * holds every word; a word in the title outranks one in a heading, which
 * outranks one in the body.
 */
export function searchDocs(dist: string, query: string, limit: number): DocsMatch[] {
  const words = [...new Set(query.toLowerCase().split(/\s+/).filter(Boolean))]
  if (words.length === 0) return []
  const phrase = words.join(' ')

  const scored: { exact: boolean; score: number; match: DocsMatch }[] = []
  for (const file of markdownFiles(dist)) {
    const page = readPage(dist, file)
    if (!page) continue
    const title = page.title.toLowerCase()
    const headings = page.sections.map((section) => (section.heading ?? '').toLowerCase())
    const text = [title, page.description.toLowerCase(), ...headings]
      .concat(page.sections.flatMap((section) => section.lines.join('\n').toLowerCase()))
      .join('\n')
    if (!words.every((word) => text.includes(word))) continue

    let score = 0
    if (title.includes(phrase)) score += 20
    if (headings.some((heading) => heading.includes(phrase))) score += 10
    for (const word of words) {
      if (title.includes(word)) score += 8
      if (headings.some((heading) => heading.includes(word))) score += 4
      if (page.description.toLowerCase().includes(word)) score += 2
      score += Math.min(occurrences(text, word), 5) / 5
    }
    // The concept page wins a tie; the changelog mentions everything, so it rarely should.
    if (page.path.startsWith('developer/core-concepts/')) score += 3
    if (page.path === 'CHANGELOG.md') score -= 10

    scored.push({ exact: title === phrase, score, match: bestSection(page, words) })
  }

  return (
    scored
      // A page titled exactly with the query comes first, whatever the others score.
      .sort(
        (a, b) =>
          Number(b.exact) - Number(a.exact) ||
          b.score - a.score ||
          a.match.path.localeCompare(b.match.path),
      )
      .slice(0, limit)
      .map(({ match }) => match)
  )
}

function occurrences(text: string, word: string): number {
  let count = 0
  for (let at = text.indexOf(word); at !== -1; at = text.indexOf(word, at + word.length)) count++
  return count
}

function hits(text: string, words: string[]): number {
  const lower = text.toLowerCase()
  return words.filter((word) => lower.includes(word)).length
}

/** The section whose heading, then whose best line, holds the most query words. */
function bestSection(page: Page, words: string[]): DocsMatch {
  let best = { score: -1, heading: null as string | null, line: '' }
  for (const section of page.sections) {
    let line = section.lines[0] ?? ''
    let lineHits = 0
    for (const candidate of section.lines) {
      const count = hits(candidate, words)
      if (count > lineHits) {
        line = candidate
        lineHits = count
      }
    }
    const score = hits(section.heading ?? '', words) * 2 + lineHits
    // A section with no lines (a heading straight above another) has nothing to quote.
    if (score > best.score && line) best = { score, heading: section.heading, line }
  }
  return {
    path: page.path,
    title: page.title,
    heading: best.heading,
    excerpt: excerpt(page.description && best.score === 0 ? page.description : best.line, words),
  }
}

const EXCERPT_LENGTH = 160

/** One line of context, cut around the first query word when the line is long. */
function excerpt(line: string, words: string[]): string {
  const text = line
    .replace(/^\s*(?:[-*>]|\d+\.)\s+/, '')
    .replace(/\s+/g, ' ')
    .trim()
  if (text.length <= EXCERPT_LENGTH) return text

  const lower = text.toLowerCase()
  const at = Math.min(...words.map((word) => lower.indexOf(word)).filter((index) => index >= 0))
  const start = Number.isFinite(at) ? Math.max(0, at - 40) : 0
  const end = start + EXCERPT_LENGTH
  return `${start > 0 ? '…' : ''}${text.slice(start, end).trim()}${end < text.length ? '…' : ''}`
}

/**
 * Regular files and folders only: a symbolic link inside the package could
 * point outside it, or loop.
 */
function markdownFiles(dir: string, base = dir): string[] {
  let found: fs.Dirent[]
  try {
    found = fs.readdirSync(dir, { withFileTypes: true })
  } catch {
    return []
  }
  return found.flatMap((entry) => {
    const full = path.join(dir, entry.name)
    if (entry.isDirectory()) return markdownFiles(full, base)
    return entry.isFile() && entry.name.endsWith('.md') ? [path.relative(base, full)] : []
  })
}

/** Removes ANSI escape sequences and control characters, which docs text has no use for. */
function plain(text: string): string {
  // biome-ignore lint/suspicious/noControlCharactersInRegex: matching them is the point
  return text.replace(/\u001b\[[0-9;?]*[ -/]*[@-~]|[\u0000-\u0008\u000b-\u001f\u007f-\u009f]/g, '')
}

/** Null when the file cannot be read or is too large to be a page. */
function readPage(dist: string, file: string): Page | null {
  let content: string
  try {
    const full = path.join(dist, file)
    if (fs.statSync(full).size > MAX_PAGE_BYTES) return null
    content = plain(fs.readFileSync(full, 'utf-8').replace(/\r\n?/g, '\n'))
  } catch {
    return null
  }
  let title = ''
  let description = ''

  const frontmatter = content.match(/^---\n([\s\S]*?)\n---(?:\n|$)/)
  if (frontmatter) {
    title = frontmatterValue(frontmatter[1], 'title')
    description = frontmatterValue(frontmatter[1], 'description')
    content = content.slice(frontmatter[0].length)
  }

  const sections: Section[] = [{ heading: null, lines: [] }]
  let inCode = false
  for (const line of content.split('\n')) {
    if (/^\s*(```|~~~)/.test(line)) inCode = !inCode
    const heading = inCode ? null : line.match(/^#{1,6}\s+(.+?)\s*#*\s*$/)
    if (heading) {
      title ||= heading[1]
      sections.push({ heading: heading[1], lines: [] })
    } else if (line.trim()) {
      sections[sections.length - 1].lines.push(line)
    }
  }

  return {
    path: file.split(path.sep).join('/'),
    title: title || path.basename(file, '.md'),
    description,
    sections,
  }
}

/** A one-line value, or a `>` / `|` block scalar on the indented lines below the key. */
function frontmatterValue(frontmatter: string, key: string): string {
  const lines = frontmatter.split('\n')
  const at = lines.findIndex((line) => line.startsWith(`${key}:`))
  if (at === -1) return ''
  const value = lines[at].slice(key.length + 1).trim()
  if (!/^[>|][-+]?$/.test(value)) return value.replace(/^(["'])(.*)\1$/, '$2')

  const block: string[] = []
  for (const line of lines.slice(at + 1)) {
    if (line.trim() && !/^\s/.test(line)) break
    block.push(line.trim())
  }
  return block.join(value.startsWith('>') ? ' ' : '\n').trim()
}
