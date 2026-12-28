// Orders the generated API references for the Mintlify sidebar: Authentication
// first, every other tag alphabetical. `rake rswag:specs:swaggerize` runs it.
//
//   node scripts/openapi/sort-paths.mts docs/api-reference/store.yaml...
//
// rswag emits paths in the order specs are loaded, and Mintlify renders one
// sidebar group per tag in the order tags first appear in `paths:`. So this
// reorders the `paths:` block by each path's primary tag, and rewrites the
// top-level `tags:` block in the same order, adding any tag an operation uses
// but swagger_helper.rb doesn't declare.
//
// It moves whole lines instead of parsing and writing the file back, which
// would reformat everything Ruby's YAML writer produced.
import fs from 'node:fs'
import { parse } from 'yaml'

const FIRST_TAG = 'Authentication'

interface Range {
  start: number
  end: number
}

interface Tag {
  name: string
  // The name as the file spells it, quotes included.
  yaml: string
}

interface PathBlock {
  tags: Tag[]
  text: string
}

export function sortText(source: string): string {
  const lines = source.split(/(?<=\n)/)

  const pathsRange = blockRange(lines, 'paths:')
  if (!pathsRange) return source

  const blocks = pathBlocks(lines, pathsRange)
  if (blocks.length === 0) return source

  const tagsRange = blockRange(lines, 'tags:')
  const tagEntries = tagsRange ? declaredTags(lines, tagsRange) : new Map<string, string>()
  for (const block of blocks) {
    for (const { name, yaml } of block.tags) {
      if (!tagEntries.has(name)) tagEntries.set(name, `- name: ${yaml}\n`)
    }
  }

  const order = [...tagEntries.keys()].sort(compareTags)
  const rank = new Map(order.map((name, index) => [name, index]))
  // A path's first tag decides its place; the sort keeps the order within a tag.
  const rankOf = ({ tags: [first] }: PathBlock) => (first && rank.get(first.name)) ?? rank.size
  const sortedPaths = blocks.toSorted((a, b) => rankOf(a) - rankOf(b))

  const replacements = [{ range: pathsRange, text: sortedPaths.map(({ text }) => text).join('') }]
  if (tagsRange) {
    const text = order.map((name) => tagEntries.get(name)).join('')
    replacements.push({ range: tagsRange, text })
  }
  // From the end of the file, so an earlier range keeps its line numbers.
  replacements.sort((a, b) => b.range.start - a.range.start)
  for (const { range, text } of replacements) {
    lines.splice(range.start, range.end - range.start, text)
  }
  return lines.join('')
}

function compareTags(a: string, b: string): number {
  if (a === FIRST_TAG || b === FIRST_TAG) return Number(b === FIRST_TAG) - Number(a === FIRST_TAG)
  const [left, right] = [a.toLowerCase(), b.toLowerCase()]
  return left < right ? -1 : Number(left > right)
}

// The body lines of a top-level key, as a range excluding the key itself.
function blockRange(lines: string[], key: string): Range | undefined {
  const start = lines.findIndex((line) => line.startsWith(key)) + 1
  if (start === 0) return
  const next = lines.findIndex((line, index) => index >= start && /^[A-Za-z]/.test(line))
  return { start, end: next === -1 ? lines.length : next }
}

function declaredTags(lines: string[], { start, end }: Range): Map<string, string> {
  const entries = new Map<string, string>()
  let current: string | undefined
  for (const line of lines.slice(start, end)) {
    if (line.startsWith('- name: ')) {
      current = scalar(line.slice('- name: '.length))
      entries.set(current, '')
    }
    if (current !== undefined) entries.set(current, entries.get(current) + line)
  }
  return entries
}

function pathBlocks(lines: string[], { start, end }: Range): PathBlock[] {
  const starts: number[] = []
  for (let i = start; i < end; i++) if (/^ {2}"?\//.test(lines[i])) starts.push(i)

  return starts.map((from, index) => {
    const block = lines.slice(from, starts[index + 1] ?? end)
    return { tags: operationTags(block), text: block.join('') }
  })
}

// Every operation's tags in a path block, in order.
function operationTags(block: string[]): Tag[] {
  const tags: Tag[] = []
  let inTags = false
  for (const line of block) {
    if (/^ {6}tags:\s*$/.test(line)) {
      inTags = true
    } else if (inTags && line.startsWith('      - ')) {
      const yaml = line.slice('      - '.length).trim()
      tags.push({ name: scalar(yaml), yaml })
    } else {
      inTags = false
    }
  }
  return tags
}

// A YAML scalar as written, quotes and escapes included.
const scalar = (text: string) => String(parse(text))

if (import.meta.main ?? fs.realpathSync(process.argv[1]) === import.meta.filename) {
  for (const file of process.argv.slice(2)) {
    const source = fs.readFileSync(file, 'utf8')
    const sorted = sortText(source)
    if (sorted === source) continue
    fs.writeFileSync(file, sorted)
    console.log(`Sorted paths and tags → ${file}`)
  }
}
