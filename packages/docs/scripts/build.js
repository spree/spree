/**
 * Converts Mintlify MDX docs to plain Markdown for AI agent consumption.
 *
 * - Strips Mintlify-specific JSX components (Info, Warning, Tabs, etc.)
 * - Inlines imported snippets
 * - Preserves frontmatter, code blocks, mermaid diagrams
 * - Outputs clean .md files to dist/
 */

import {
  existsSync,
  mkdirSync,
  readdirSync,
  readFileSync,
  rmSync,
  statSync,
  writeFileSync,
} from 'fs'
import { dirname, join, relative, resolve } from 'path'
import { convertContent, extractFrontmatter, resolveImports, rewriteLinks } from './convert.js'

const ROOT = resolve(import.meta.dirname, '..', '..', '..')
const DOCS_DIR = join(ROOT, 'docs')
const DIST_DIR = resolve(import.meta.dirname, '..', 'dist')

// Directories to include in the output
const INCLUDE_DIRS = ['developer', 'api-reference', 'integrations']

// Paths to exclude (relative to DOCS_DIR)
const EXCLUDE_PATHS = [
  // Spree 5 docs: the package documents the version a project runs, which is Spree 6.
  'v5/',
  'developer/storefront/rails',
  // API v2 (Spree 5): an agent reading these writes code Spree 6 does not run.
  'api-reference/v2/',
  'api-reference/storefront/',
  'api-reference/platform/',
  'api-reference/tutorials/',
  // Upgrade guides for releases before Spree 6: a Spree 6 project has no use for them.
  'developer/upgrades/2.',
  'developer/upgrades/3.',
  'developer/upgrades/4.',
  'developer/upgrades/5.0-',
  'developer/upgrades/5.1-',
  'developer/upgrades/5.2-',
  'developer/upgrades/5.3-',
  'developer/upgrades/5.4-',
  'developer/upgrades/5.5-',
]

// ---------------------------------------------------------------------------
// Snippet resolution (uses filesystem — not in convert.js)
// ---------------------------------------------------------------------------

const snippetCache = new Map()

function resolveSnippet(importPath) {
  const absPath = join(DOCS_DIR, importPath.replace(/^\//, ''))
  if (snippetCache.has(absPath)) return snippetCache.get(absPath)

  if (!existsSync(absPath)) {
    snippetCache.set(absPath, '')
    return ''
  }

  let content = readFileSync(absPath, 'utf-8')
  content = resolveImports(content, resolveSnippet)
  content = convertContent(content)
  snippetCache.set(absPath, content)
  return content
}

// ---------------------------------------------------------------------------
// File processing
// ---------------------------------------------------------------------------

function processFile(filePath, isShipped) {
  const content = readFileSync(filePath, 'utf-8')

  const { frontmatter, body } = extractFrontmatter(content)
  const fileRelDir = dirname(relative(DOCS_DIR, filePath))

  let processed = body
  processed = resolveImports(processed, resolveSnippet)
  processed = convertContent(processed)
  processed = rewriteLinks(processed, fileRelDir, isShipped)

  if (frontmatter) {
    processed = frontmatter + '\n' + processed.trim() + '\n'
  } else {
    processed = processed.trim() + '\n'
  }

  return processed
}

function walkDir(dir, fileList = []) {
  for (const entry of readdirSync(dir)) {
    const full = join(dir, entry)
    if (statSync(full).isDirectory()) {
      walkDir(full, fileList)
    } else if (entry.endsWith('.mdx') || entry.endsWith('.md')) {
      fileList.push(full)
    }
  }
  return fileList
}

// ---------------------------------------------------------------------------
// Main
// ---------------------------------------------------------------------------

// A page removed from the docs must not linger in dist/ and ship.
rmSync(DIST_DIR, { recursive: true, force: true })

const pages = []

for (const dir of INCLUDE_DIRS) {
  const sourceDir = join(DOCS_DIR, dir)
  if (!existsSync(sourceDir)) {
    console.warn(`Skipping ${dir}: directory not found`)
    continue
  }

  for (const file of walkDir(sourceDir)) {
    const rel = relative(DOCS_DIR, file)
    if (EXCLUDE_PATHS.some((ex) => rel.startsWith(ex))) continue
    pages.push({ file, rel })
  }
}

const shipped = new Set(pages.map(({ rel }) => rel.replace(/\.mdx?$/, '')))
const isShipped = (page) => shipped.has(page)

for (const { file, rel } of pages) {
  const outPath = join(DIST_DIR, rel.replace(/\.mdx$/, '.md'))

  mkdirSync(dirname(outPath), { recursive: true })
  writeFileSync(outPath, processFile(file, isShipped))
}

const totalFiles = pages.length

// ---------------------------------------------------------------------------
// Copy OpenAPI specs
// ---------------------------------------------------------------------------

const OPENAPI_FILES = [
  'api-reference/store.yaml',
  'api-reference/admin.yaml',
  'api-reference/seller.yaml',
]

for (const file of OPENAPI_FILES) {
  const src = join(DOCS_DIR, file)
  // The README and every scaffolded AGENTS.md send agents to these files.
  if (!existsSync(src)) {
    console.error(`@spree/docs: OpenAPI spec ${file} not found`)
    process.exit(1)
  }
  const dest = join(DIST_DIR, file)
  mkdirSync(dirname(dest), { recursive: true })
  writeFileSync(dest, readFileSync(src, 'utf-8'))
}

// What each Spree release changed, for a project checking an upgrade offline.
writeFileSync(join(DIST_DIR, 'CHANGELOG.md'), readFileSync(join(ROOT, 'CHANGELOG.md'), 'utf-8'))

console.log(`@spree/docs: converted ${totalFiles} pages to ${DIST_DIR}`)

// Source directories that go missing are only warned about above, so a build
// that lost most of the docs would otherwise still pass and publish.
const MIN_FILES = 100
if (totalFiles < MIN_FILES) {
  console.error(`@spree/docs: expected at least ${MIN_FILES} pages, got ${totalFiles}`)
  process.exit(1)
}
