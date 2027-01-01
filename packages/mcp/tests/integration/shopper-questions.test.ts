/**
 * Common shopper questions, answered the way an agent would: by calling the
 * store tools, with no model in the loop. Each entry is the tool calls for
 * one question and what their answers must hold. Run against this worktree's
 * Rails server and its sample data (see README, "Testing").
 *
 * To add a question, add an entry to QUESTIONS.
 */
import { createClient } from '@spree/sdk'
import { describe, expect, inject, it } from 'vitest'
import { createStoreMcpHandler } from '../../src/store'

/** The most Store API calls one tool call may make. */
const MAX_CALLS_PER_TOOL = 3

let apiCalls: string[] = []
const recordingFetch: typeof fetch = (input, init) => {
  const url = new URL(
    typeof input === 'string' ? input : input instanceof URL ? input.href : input.url,
  )
  // The handler's own check of its key reads the store record; it is not the tool's.
  if (url.pathname !== '/api/v3/store/store')
    apiCalls.push(`${init?.method ?? 'GET'} ${url.pathname}`)
  return fetch(input, init)
}

const client = createClient({
  baseUrl: inject('baseUrl'),
  publishableKey: inject('serverSideKey'),
  retry: false,
  fetch: recordingFetch,
})
const handler = createStoreMcpHandler({ client, getCallerAddress: () => '203.0.113.7' })

type Answer = Record<string, any>

let requestId = 1

/** Calls one tool as an agent would, and checks it kept to its Store API calls. */
async function call(name: string, args: Record<string, unknown> = {}): Promise<Answer> {
  apiCalls = []
  const response = await handler(
    new Request('https://shop.example.test/mcp', {
      method: 'POST',
      headers: {
        'content-type': 'application/json',
        accept: 'application/json, text/event-stream',
      },
      body: JSON.stringify({
        jsonrpc: '2.0',
        id: requestId++,
        method: 'tools/call',
        params: { name, arguments: args },
      }),
    }),
  )
  expect(response.status, `${name} answered HTTP ${response.status}`).toBe(200)
  const body = (await response.json()) as {
    result: { isError: boolean; structuredContent?: Answer; content: Array<{ text: string }> }
  }
  expect(body.result.isError, `${name} refused: ${body.result.content[0]?.text}`).toBe(false)
  expect(apiCalls.length, `${name} made ${apiCalls.join(', ')}`).toBeLessThanOrEqual(
    MAX_CALLS_PER_TOOL,
  )
  return body.result.structuredContent ?? {}
}

/** The lowest price a UCP product can be bought at, in minor units. */
function lowestPrice(product: Answer): number {
  return product.price_range.min.amount
}

interface Question {
  question: string
  ask(): Promise<void>
}

const QUESTIONS: Question[] = [
  {
    question: 'What are your newest products?',
    async ask() {
      const { products } = await call('search_catalog', {
        catalog: { sort: '-available_on', pagination: { limit: 10 } },
      })

      expect(products.length).toBeGreaterThan(1)
      const dates = products.map((product: Answer) => product.published_at)
      for (const date of dates) expect(date).toMatch(/^\d{4}-\d{2}-\d{2}T/)
      expect([...dates].sort().reverse()).toEqual(dates)
    },
  },
  {
    question: 'What are your best sellers?',
    async ask() {
      const { records } = await call('list_collections', { limit: 50 })
      const bestSellers = records.find((collection: Answer) => /best.?sell/i.test(collection.name))
      expect(bestSellers, 'the sample data has a Best Sellers collection').toBeDefined()

      const collection = await call('get_collection', { id: bestSellers.id })
      expect(collection.next_step).toContain('filters.collection')

      // With no sort, the merchant's order: this collection's is best selling.
      const inCollection = await call('search_catalog', {
        catalog: { filters: { collection: bestSellers.id }, pagination: { limit: 25 } },
      })
      const bestSelling = await call('search_catalog', {
        catalog: {
          filters: { collection: bestSellers.id },
          sort: 'best_selling',
          pagination: { limit: 25 },
        },
      })
      expect(inCollection.products.length).toBeGreaterThan(0)
      expect(inCollection.products.map((product: Answer) => product.id)).toEqual(
        bestSelling.products.map((product: Answer) => product.id),
      )
    },
  },
  {
    question: 'What can I get for under 50?',
    async ask() {
      const { products } = await call('search_catalog', {
        catalog: { filters: { price: { max: 5000 } }, pagination: { limit: 25 } },
      })

      expect(products.length).toBeGreaterThan(0)
      for (const product of products) expect(lowestPrice(product)).toBeLessThanOrEqual(5000)
    },
  },
  {
    // Every sample product has a color, only some a size: the same filter answers either.
    question: 'Do you have anything in black, in stock?',
    async ask() {
      const { filters } = await call('get_product_filters')
      const color = filters.find(
        (filter: Answer) => filter.type === 'option' && filter.name === 'color',
      )
      const black = color.options.find((option: Answer) => option.name === 'black')
      expect(black, 'the sample data has a black color').toBeDefined()

      const { products } = await call('search_catalog', {
        catalog: { filters: { options: [black.id], in_stock: true }, pagination: { limit: 25 } },
      })

      expect(products.length).toBeGreaterThan(0)
      for (const product of products) {
        const variant = product.variants.find((candidate: Answer) =>
          candidate.options?.some((option: Answer) => option.id === black.id),
        )
        expect(variant, `${product.title} has a black variant`).toBeDefined()
        expect(variant.availability.available).toBe(true)
      }
    },
  },
  {
    question: "What's on sale?",
    async ask() {
      const { records } = await call('list_collections', { limit: 50 })
      const sale = records.find((collection: Answer) => /sale/i.test(collection.name))
      expect(sale, 'the sample data has an On Sale collection').toBeDefined()

      const { products } = await call('search_catalog', {
        catalog: { filters: { collection: sale.id }, pagination: { limit: 25 } },
      })

      expect(products.length).toBeGreaterThan(0)
      // A sale shows as a list price above the price.
      const discounted = products.filter((product: Answer) =>
        product.variants.some(
          (variant: Answer) =>
            variant.list_price && variant.list_price.amount > variant.price.amount,
        ),
      )
      expect(discounted.length).toBeGreaterThan(0)
    },
  },
  {
    question: 'What is your return policy?',
    async ask() {
      const { records } = await call('list_policies')
      const returns = records.find((policy: Answer) => /return/i.test(policy.name))
      expect(returns, 'the store has a returns policy').toBeDefined()

      const policy = await call('get_policy', { id: returns.id })
      expect(policy.id).toBe(returns.id)
      // The sample data's policies have no text yet; a real store's do.
      expect(policy).toHaveProperty('body')
    },
  },
  {
    question: 'What do you have in this category?',
    async ask() {
      const { records } = await call('list_categories', { limit: 100 })
      const leaf = records.find((category: Answer) => category.children_count === 0)
      expect(leaf).toBeDefined()

      const category = await call('get_category', { id: leaf.id })
      expect(category.next_step).toContain('filters.categories')

      const { products } = await call('search_catalog', {
        catalog: { filters: { categories: [leaf.id] }, pagination: { limit: 25 } },
      })
      expect(products.length).toBeGreaterThan(0)
      for (const product of products) {
        expect(product.categories.map((entry: Answer) => entry.value)).toContain(leaf.id)
      }
    },
  },
]

describe('shopper questions, answered from the store tools alone', () => {
  it.each(QUESTIONS.map((entry) => [entry.question, entry] as const))('%s', async (_, entry) => {
    await entry.ask()
  })
})
