import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { Command } from 'commander'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { findLocalDocs, registerDocsCommand, searchDocs } from '../src/commands/docs'

// The colours the CLI adds itself, which are on in CI and off in a plain shell.
// biome-ignore lint/suspicious/noControlCharactersInRegex: matching ANSI SGR escapes
const stripColors = (text: string) => text.replace(/\x1b\[[0-9;]*m/g, '')

let projectDir: string
let dist: string

function writePage(relative: string, content: string): void {
  const file = path.join(dist, relative)
  fs.mkdirSync(path.dirname(file), { recursive: true })
  fs.writeFileSync(file, content)
}

beforeEach(() => {
  projectDir = fs.mkdtempSync(path.join(os.tmpdir(), 'spree-docs-'))
  const pkgDir = path.join(projectDir, 'node_modules', '@spree', 'docs')
  dist = path.join(pkgDir, 'dist')
  fs.mkdirSync(dist, { recursive: true })
  fs.writeFileSync(path.join(pkgDir, 'package.json'), JSON.stringify({ version: '6.0.7' }))
  fs.mkdirSync(path.join(projectDir, 'server'))
  fs.mkdirSync(path.join(projectDir, 'apps', 'dashboard'), { recursive: true })

  writePage(
    'developer/core-concepts/pricing.md',
    '---\ntitle: "Price Lists"\ndescription: Prices per market.\n---\n\nIntro.\n\n## Overview\n\nA price list overrides the base price.\n',
  )
  writePage(
    'developer/customization/events.md',
    '---\ntitle: Events\n---\n\n## Price list events\n\nPublished when a price list changes.\n',
  )
  writePage(
    'developer/tutorial/catalog.md',
    '# Catalog tutorial\n\nSome text.\n\n## Prices\n\nSet a price on the default variant, then add it to a price list.\n',
  )
  writePage('api-reference/store-api/carts.md', '---\ntitle: Carts\n---\n\nAdd items.\n')
  fs.writeFileSync(path.join(dist, 'api-reference', 'store.yaml'), 'openapi: 3.0.0\n')
})

afterEach(() => {
  vi.restoreAllMocks()
  process.exitCode = undefined
  fs.rmSync(projectDir, { recursive: true, force: true })
})

async function runDocs(cwd: string, argv: string[]): Promise<{ out: string; err: string }> {
  let out = ''
  let err = ''
  vi.spyOn(process, 'cwd').mockReturnValue(cwd)
  vi.spyOn(console, 'log').mockImplementation((line = '') => {
    out += `${line}\n`
  })
  vi.spyOn(process.stderr, 'write').mockImplementation((chunk) => {
    err += String(chunk)
    return true
  })
  const program = new Command().exitOverride()
  registerDocsCommand(program)
  await program.parseAsync(['docs', ...argv], { from: 'user' })
  return { out, err }
}

describe('findLocalDocs', () => {
  it('finds the package from the project root, server/ and apps/*', () => {
    for (const dir of ['.', 'server', 'apps/dashboard']) {
      expect(findLocalDocs(path.join(projectDir, dir))).toEqual({ path: dist, version: '6.0.7' })
    }
  })

  it('returns null when the package is not installed', () => {
    fs.rmSync(path.join(projectDir, 'node_modules'), { recursive: true })
    expect(findLocalDocs(path.join(projectDir, 'server'))).toBeNull()
  })
})

describe('searchDocs', () => {
  it('ranks title matches, then heading matches, then body matches', () => {
    expect(searchDocs(dist, 'Price List', 10).map((result) => result.path)).toEqual([
      'developer/core-concepts/pricing.md',
      'developer/customization/events.md',
      'developer/tutorial/catalog.md',
    ])
  })

  it('requires every word, ignoring case', () => {
    expect(searchDocs(dist, 'PRICE default', 10).map((result) => result.path)).toEqual([
      'developer/tutorial/catalog.md',
    ])
    expect(searchDocs(dist, 'price carts', 10)).toEqual([])
  })

  it('returns the section and line that hold the words', () => {
    expect(searchDocs(dist, 'default variant', 10)[0]).toEqual({
      path: 'developer/tutorial/catalog.md',
      title: 'Catalog tutorial',
      heading: 'Prices',
      excerpt: 'Set a price on the default variant, then add it to a price list.',
    })
  })

  it('stops at the limit', () => {
    expect(searchDocs(dist, 'price', 2)).toHaveLength(2)
  })

  it('puts the page titled with the query first, and the changelog after concept pages', () => {
    writePage('developer/core-concepts/carts.md', '---\ntitle: Carts\n---\n\nA cart holds items.\n')
    writePage(
      'api-reference/store-api/cart-items.md',
      '---\ntitle: Carts and items\n---\n\nCarts carts carts.\n',
    )
    writePage('CHANGELOG.md', '# Changelog\n\n## Carts\n\nCarts changed.\n')

    expect(searchDocs(dist, 'carts', 10).map((result) => result.path)).toEqual([
      'developer/core-concepts/carts.md',
      'api-reference/store-api/carts.md',
      'api-reference/store-api/cart-items.md',
      'CHANGELOG.md',
    ])
  })

  it('strips terminal escape sequences and control characters from what it prints', () => {
    writePage(
      'developer/evil.md',
      '---\ntitle: "Evil \u001b]0;owned\u0007page"\n---\n\n## Head\u001b[2J\n\nGrab \u001b[31mthe\u001b[0m \u0008widget\r\n',
    )

    expect(searchDocs(dist, 'widget', 10)).toEqual([
      {
        path: 'developer/evil.md',
        title: 'Evil ]0;ownedpage',
        heading: 'Head',
        excerpt: 'Grab the widget',
      },
    ])
  })

  it('puts a page titled exactly with the query ahead of a higher-scoring partial match', () => {
    writePage(
      'api-reference/store-api/cart-items.md',
      '---\ntitle: Carts and items\ndescription: Carts hold items.\n---\n\n## Carts\n\nCarts carts carts.\n',
    )

    expect(searchDocs(dist, 'carts', 1).map((result) => result.path)).toEqual([
      'api-reference/store-api/carts.md',
    ])
  })

  it('reads folded and literal block values in the frontmatter', () => {
    writePage(
      'developer/deployment/cdn.md',
      '---\ntitle: CDN\ndescription: >-\n  Serve images through a\n  content delivery network.\nsidebar: |\n  ignored\n---\n\nBody.\n',
    )
    writePage('developer/deployment/literal.md', '---\ntitle: |-\n  Literal title\n---\n\nBody.\n')

    expect(searchDocs(dist, 'delivery network', 10)).toEqual([
      {
        path: 'developer/deployment/cdn.md',
        title: 'CDN',
        heading: null,
        excerpt: 'Serve images through a content delivery network.',
      },
    ])
    expect(searchDocs(dist, 'literal', 10)[0]?.title).toBe('Literal title')
  })

  it('skips unreadable, oversized and linked files instead of failing the search', () => {
    writePage('developer/broken.md', '---\ntitle: [unclosed\n\nwidget\n')
    writePage('developer/huge.md', `# Huge widget\n${'x'.repeat(3 * 1024 * 1024)}`)
    fs.writeFileSync(path.join(projectDir, 'outside.md'), '# Outside widget\n')
    fs.symlinkSync(path.join(projectDir, 'outside.md'), path.join(dist, 'developer', 'linked.md'))
    fs.symlinkSync(projectDir, path.join(dist, 'developer', 'loop'))

    expect(searchDocs(dist, 'widget', 10).map((result) => result.path)).toEqual([
      'developer/broken.md',
    ])
  })
})

describe('spree docs', () => {
  it('prints matches as paths relative to the current folder', async () => {
    const { out } = await runDocs(path.join(projectDir, 'server'), [
      'price',
      'list',
      '--limit',
      '1',
    ])

    expect(out).toContain('../node_modules/@spree/docs/dist/developer/core-concepts/pricing.md')
    expect(out).toContain('Price Lists › Overview')
    expect(out).not.toContain('events.md')
    expect(process.exitCode).toBeUndefined()
  })

  it('prints JSON with paths relative to the docs folder', async () => {
    const { out } = await runDocs(path.join(projectDir, 'apps', 'dashboard'), ['carts', '--json'])

    expect(JSON.parse(out)).toEqual({
      docs: { path: dist, version: '6.0.7' },
      query: 'carts',
      results: [
        {
          path: 'api-reference/store-api/carts.md',
          title: 'Carts',
          heading: null,
          excerpt: 'Add items.',
        },
      ],
    })
  })

  it('lists the sections and online docs without a query', async () => {
    const { out } = await runDocs(projectDir, ['--json'])

    expect(JSON.parse(out)).toEqual({
      docs: { path: dist, version: '6.0.7' },
      sections: [
        { name: 'api-reference/', contents: ['store-api/', 'store.yaml'] },
        { name: 'developer/', contents: ['core-concepts/', 'customization/', 'tutorial/'] },
      ],
      online: [
        'https://spreecommerce.org/docs/llms.txt',
        'https://spreecommerce.org/docs/developer/upgrades/spree-6-vs-older-versions',
      ],
    })

    const text = stripColors((await runDocs(projectDir, [])).out)
    expect(text).toContain('(@spree/docs 6.0.7)')
    expect(text).toContain('Spree docs for this project: node_modules/@spree/docs/dist')
    expect(text).toContain('Add .md to any docs page URL')
  })

  it('strips control characters from names it prints, and keeps them in JSON', async () => {
    fs.mkdirSync(path.join(dist, 'evil\u001b[2Jdir'))
    fs.writeFileSync(
      path.join(projectDir, 'node_modules', '@spree', 'docs', 'package.json'),
      JSON.stringify({ version: '6.0.7\u001b]0;owned\u0007' }),
    )

    // Only the CLI's own colours are removed here: the planted sequences are
    // not colour codes, so one that got through would still fail below.
    const text = stripColors((await runDocs(projectDir, [])).out)
    expect(text).not.toContain('\u001b')
    expect(text).not.toContain('\u0007')
    expect(text).toContain('evildir/')
    expect(text).toContain('(@spree/docs 6.0.7]0;owned)')

    const json = await runDocs(projectDir, ['--json'])
    expect(
      JSON.parse(json.out).sections.map((section: { name: string }) => section.name),
    ).toContain('evil\u001b[2Jdir/')
  })

  it('exits 1 when nothing matches', async () => {
    const { err } = await runDocs(projectDir, ['nothing-like-this'])

    expect(err).toContain('No pages match "nothing-like-this"')
    expect(process.exitCode).toBe(1)
  })

  it('says the package is missing and points online', async () => {
    fs.rmSync(path.join(projectDir, 'node_modules'), { recursive: true })

    const { out, err } = await runDocs(projectDir, ['price'])
    expect(err).toContain('@spree/docs is not installed here')
    expect(out).toContain('https://spreecommerce.org/docs/llms.txt')
    expect(process.exitCode).toBe(1)

    const json = await runDocs(projectDir, ['price', '--json'])
    expect(JSON.parse(json.out)).toEqual({ docs: null, query: 'price', results: [] })
  })
})
