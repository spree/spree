import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import path from 'node:path'
import { afterEach, describe, expect, it } from 'vitest'
import { renderMethodDocs } from '../scripts/method-docs'

const LINK = 'https://spreecommerce.org/docs/api-reference/store-api'

const SPEC = `
paths:
  "/api/v3/store/products":
    get:
      tags: [Products]
      summary: List products
  "/api/v3/store/products/{id}":
    get:
      tags: [Products]
      summary: Get a product
`

let root: string

function setUp(client: string, examples: Record<string, string> = {}) {
  root = mkdtempSync(path.join(tmpdir(), 'method-docs-'))
  const packageDir = path.join(root, 'packages', 'sdk')
  mkdirSync(path.join(packageDir, 'src'), { recursive: true })
  mkdirSync(path.join(packageDir, 'examples'), { recursive: true })
  mkdirSync(path.join(root, 'docs', 'api-reference'), { recursive: true })
  writeFileSync(path.join(root, 'docs', 'api-reference', 'store.yaml'), SPEC)
  writeFileSync(path.join(packageDir, 'src', 'store-client.ts'), client)
  for (const [file, body] of Object.entries(examples)) {
    mkdirSync(path.dirname(path.join(packageDir, 'examples', file)), { recursive: true })
    writeFileSync(path.join(packageDir, 'examples', file), body)
  }
  return packageDir
}

function render(packageDir: string) {
  const result = renderMethodDocs('store', packageDir)
  writeFileSync(path.join(packageDir, result.file), result.generated)
  return result
}

afterEach(() => rmSync(root, { recursive: true, force: true }))

describe('renderMethodDocs', () => {
  it('adds the example and the API reference link, keeping hand-written tags', () => {
    const packageDir = setUp(
      `export class StoreClient {
  readonly products = {
    /**
     * Lists products.
     * @param params - Filters
     */
    list: (params?: object) => this.request('GET', '/products', { params }),
  }
}
`,
      {
        'products/list.ts': `// region:example
const products = await client.products.list()
// endregion:example
`,
      },
    )

    const first = render(packageDir)
    expect(first.generated).toContain(`     * Lists products.
     * @param params - Filters
     * @example
     * \`\`\`ts
     * const products = await client.products.list()
     * \`\`\`
     * @see {@link ${LINK}/products/list-products | API reference}
     */
    list:`)

    const second = render(packageDir)
    expect(second.generated).toBe(second.current)
  })

  it('drops a link to an operation the API reference no longer has', () => {
    const packageDir = setUp(`export class StoreClient {
  readonly products = {
    /**
     * Reads one product.
     *
     * @see {@link ${LINK}/products/get-one-product | API reference}
     */
    get: (id: string) => this.request('GET', \`/products/\${id}\`),
    /**
     * @see {@link ${LINK}/products/old | API reference}
     */
    delete: (id: string) => this.request('DELETE', \`/products/\${id}\`),
    /** Untouched. */
    update: (id: string) => this.request('PATCH', \`/products/\${id}\`),
  }
}
`)

    expect(render(packageDir).generated).toBe(`export class StoreClient {
  readonly products = {
    /**
     * Reads one product.
     *
     * @see {@link ${LINK}/products/get-a-product | API reference}
     */
    get: (id: string) => this.request('GET', \`/products/\${id}\`),
    delete: (id: string) => this.request('DELETE', \`/products/\${id}\`),
    /** Untouched. */
    update: (id: string) => this.request('PATCH', \`/products/\${id}\`),
  }
}
`)
  })

  it('drops an example whose file is gone and keeps the one on request', () => {
    const client = `export class StoreClient {
  /**
   * Calls any endpoint.
   *
   * @example
   * \`\`\`ts
   * await client.request('GET', '/brands')
   * \`\`\`
   */
  readonly request: RequestFn
  readonly products = {
    /**
     * Updates a product.
     *
     * @example
     * \`\`\`ts
     * await client.products.update('prod_1')
     * \`\`\`
     */
    update: (id: string) => this.request('PATCH', \`/products/\${id}\`),
  }
}
`
    const packageDir = setUp(client)

    expect(render(packageDir).generated).toBe(
      client.replace(
        `     * Updates a product.
     *
     * @example
     * \`\`\`ts
     * await client.products.update('prod_1')
     * \`\`\`
     */`,
        `     * Updates a product.
     */`,
      ),
    )
  })
})
