import type { CategorySort } from '@spree/sdk'
import type { Json } from '../../json'
import { compact, isObject } from '../../json'
import type { Localization } from '../store'
import type { JsonSchema, StoreTool, StoreToolResult } from './tool'
import { refusalFor } from './tool'

// Tools UCP has no equivalent for keep Spree's names and answer with the
// Store API's own records, decimal string prices included.

export const DEFAULT_LIMIT = 10
/** The Store API's own page ceiling. */
export const MAX_LIMIT = 100
/** Far past any catalog an agent pages through, and short of an offset that overflows. */
export const MAX_PAGE = 10_000

const LOCALE = { type: 'string', description: 'Language to answer in, e.g. "de"' }

function pageParams(defaultLimit = DEFAULT_LIMIT): Record<string, JsonSchema> {
  return {
    limit: {
      type: 'integer',
      description: `Records per page (default ${defaultLimit}, at most ${MAX_LIMIT}). When total exceeds count, pass next_page as page to fetch the rest.`,
    },
    page: {
      type: 'integer',
      description: `Page number, starting at 1 (default 1, at most ${MAX_PAGE})`,
    },
  }
}

function expandParam(example: string): JsonSchema {
  return {
    type: 'array',
    description: `Related records to include, e.g. ${example}`,
    items: { type: 'string' },
  }
}

function schema(properties: Record<string, JsonSchema>, required: string[] = []): JsonSchema {
  return { type: 'object', properties, required }
}

interface Page {
  data: unknown[]
  meta?: { count?: number; page?: number; pages?: number; next?: number | null }
}

/** A page of records, with what the endpoint counted. */
async function list(read: () => Promise<Page>): Promise<StoreToolResult> {
  try {
    const response = await read()
    const meta = response.meta ?? {}
    const records = Array.isArray(response.data) ? response.data : []
    const next = typeof meta.next === 'number' && meta.next <= MAX_PAGE ? meta.next : undefined
    return compact({
      // The count the store holds, not the size of this page, which a model
      // would otherwise report as the answer.
      total: meta.count ?? records.length,
      count: records.length,
      page: meta.page,
      pages: meta.pages,
      // Past MAX_PAGE a page is clamped back, so following it would loop.
      next_page: next,
      records,
    })
  } catch (caught) {
    return { error: refusalFor(caught).message }
  }
}

/** One record, or the whole of an answer that is not a list. */
async function fetch(read: () => Promise<unknown>): Promise<StoreToolResult> {
  try {
    const record = await read()
    return isObject(record) ? record : {}
  } catch (caught) {
    return { error: refusalFor(caught).message }
  }
}

function limitFor(value: unknown, defaultLimit = DEFAULT_LIMIT): number {
  const limit = integer(value)
  return limit === undefined ? defaultLimit : Math.min(Math.max(limit, 1), MAX_LIMIT)
}

function pageFor(value: unknown): number {
  return Math.min(Math.max(integer(value) ?? 1, 1), MAX_PAGE)
}

function integer(value: unknown): number | undefined {
  if (typeof value === 'number' && Number.isFinite(value)) return Math.trunc(value)
  if (typeof value === 'string' && /^-?\d+$/.test(value.trim())) return Number.parseInt(value, 10)
  return undefined
}

function text(value: unknown): string | undefined {
  return typeof value === 'string' && value !== '' ? value : undefined
}

function strings(value: unknown): string[] | undefined {
  const values = Array.isArray(value)
    ? value.filter((item): item is string => typeof item === 'string')
    : []
  return values.length > 0 ? values : undefined
}

function filters(value: unknown): Json | undefined {
  return isObject(value) && Object.keys(value).length > 0 ? value : undefined
}

function localized(args: Json): Localization {
  return compact({
    locale: text(args.locale),
    currency: text(args.currency),
    country: text(args.country),
  })
}

const getProductFilters: StoreTool = {
  name: 'get_product_filters',
  title: 'Get product filters',
  description:
    "List what a product search can be narrowed by — the price range, availability, options such as size or colour with their value ids, and a category's subcategories when category_id is given — with how many products each matches, plus the sort orders on offer. Pass the same query, category and filters as the search.",
  inputSchema: schema({
    query: { type: 'string', description: 'Words the shopper searched for' },
    category_id: { type: 'string', description: 'A category, by id (ctg_…) or permalink' },
    collection_id: { type: 'string', description: 'A collection, by id (coll_…) or permalink' },
    filters: {
      type: 'object',
      description: 'Store API filters already applied, e.g. {"price_gte": "20"}',
    },
    currency: {
      type: 'string',
      description: 'ISO 4217 code to show prices in, e.g. "EUR". Must be one list_markets names.',
    },
    locale: {
      type: 'string',
      description: 'Language to answer in, e.g. "de". Must be one list_markets names.',
    },
    country: {
      type: 'string',
      description:
        'ISO 3166-1 alpha-2 code of the shopper\'s country, e.g. "DE". Selects the market that sells there, with its currency, language and assortment.',
    },
  }),
  call: ({ store }, args) => {
    // An argument given wins over the same key in `filters`.
    const q = compact({
      ...(filters(args.filters) ?? {}),
      ...compact({ search: text(args.query) }),
    })
    return fetch(() =>
      store.products.filters(
        compact({
          q: Object.keys(q).length > 0 ? q : undefined,
          category_id: text(args.category_id),
          collection_id: text(args.collection_id),
        }),
        localized(args),
      ),
    )
  },
}

const listCategories: StoreTool = {
  name: 'list_categories',
  title: 'List categories',
  description:
    'List the categories products are organized in. Each tree starts at a root of depth 0, such as "Clothing", whose children are depth 1. Filter with {"depth_eq": 0} for the roots, {"parent_id_eq": "ctg_…"} for one category\'s children or {"name_cont": "shoe"} by name. Pass a category\'s id to search_catalog in filters.categories to browse it.',
  inputSchema: schema({
    filters: { type: 'object', description: 'Store API filters, e.g. {"depth_eq": 0}' },
    sort: { type: 'string', description: 'A field to sort by, - for descending, e.g. "name"' },
    expand: expandParam('["children", "ancestors"]'),
    ...pageParams(),
    locale: LOCALE,
  }),
  call: ({ store }, args) =>
    list(() =>
      store.categories.list(
        compact({
          q: filters(args.filters),
          // Passed as given: the Store API refuses a sort it does not offer.
          sort: text(args.sort) as CategorySort | undefined,
          expand: strings(args.expand),
          limit: limitFor(args.limit),
          page: pageFor(args.page),
        }),
        localized(args),
      ),
    ),
}

const getCategory: StoreTool = {
  name: 'get_category',
  title: 'Get a category',
  description:
    'Read one category by id (ctg_…) or permalink (e.g. "clothing/shirts"), with its description. Expand children or ancestors to move through the tree. It does not list products: call search_catalog with filters.categories set to its id for those.',
  inputSchema: schema(
    {
      id: { type: 'string', description: "The category's id (ctg_…) or permalink" },
      expand: expandParam('["children", "ancestors"]'),
      locale: LOCALE,
    },
    ['id'],
  ),
  call: async ({ store }, args) =>
    withProductsStep(
      await fetch(() =>
        store.categories.get(
          String(args.id),
          compact({ expand: strings(args.expand) }),
          localized(args),
        ),
      ),
      (id) => `List this category's products with search_catalog, filters.categories: ["${id}"].`,
    ),
}

const listCollections: StoreTool = {
  name: 'list_collections',
  title: 'List collections',
  description:
    "List the collections the store curates — a sale, new arrivals, a gift guide. Pass a collection's id to get_collection to read it.",
  inputSchema: schema({
    filters: { type: 'object', description: 'Store API filters, e.g. {"permalink_cont": "sale"}' },
    ...pageParams(),
    locale: LOCALE,
  }),
  call: ({ store }, args) =>
    list(() =>
      store.collections.list(
        compact({
          q: filters(args.filters),
          limit: limitFor(args.limit),
          page: pageFor(args.page),
        }),
        localized(args),
      ),
    ),
}

const getCollection: StoreTool = {
  name: 'get_collection',
  title: 'Get a collection',
  description:
    "Read one collection by id (coll_…) or permalink, with its description. It does not list products: call search_catalog with filters.collection set to its id for those, in the merchant's order.",
  inputSchema: schema(
    {
      id: { type: 'string', description: "The collection's id (coll_…) or permalink" },
      locale: LOCALE,
    },
    ['id'],
  ),
  call: async ({ store }, args) =>
    withProductsStep(
      await fetch(() => store.collections.get(String(args.id), localized(args))),
      (id) => `List this collection's products with search_catalog, filters.collection: "${id}".`,
    ),
}

/** Tells the agent where a grouping's products are, since reading one does not list them. */
function withProductsStep(answer: StoreToolResult, step: (id: string) => string): StoreToolResult {
  if (typeof answer.error === 'string' || typeof answer.id !== 'string') return answer
  return { ...answer, next_step: step(answer.id) }
}

const getStore: StoreTool = {
  name: 'get_store',
  title: 'Get store details',
  description:
    "Read the store's public details: its name, logo, social accounts, customer support email and search engine title and description.",
  inputSchema: schema({ locale: LOCALE }),
  call: async ({ store }, args) => {
    const answer = await fetch(() => store.store.get(localized(args)))
    // For the storefront's server and the store's profile, not for a shopper.
    delete answer.server_side_key
    delete answer.signing_jwk
    return answer
  },
}

const listPolicies: StoreTool = {
  name: 'list_policies',
  title: 'List policies',
  description:
    "List the store's policies, such as returns, shipping, privacy and terms of service. Call get_policy for one policy's full text.",
  inputSchema: schema({ ...pageParams(MAX_LIMIT), locale: LOCALE }),
  call: ({ store }, args) =>
    list(() =>
      store.policies.list(
        { limit: limitFor(args.limit, MAX_LIMIT), page: pageFor(args.page) },
        localized(args),
      ),
    ),
}

const getPolicy: StoreTool = {
  name: 'get_policy',
  title: 'Get a policy',
  description:
    'Read one policy in full, by id (pol_…) or slug (e.g. "return-policy"). Quote it rather than paraphrasing when a shopper asks what the store allows.',
  inputSchema: schema(
    {
      id: {
        type: 'string',
        description: "The policy's id (pol_…) or slug, as list_policies returns it",
      },
      locale: LOCALE,
    },
    ['id'],
  ),
  call: ({ store }, args) => fetch(() => store.policies.get(String(args.id), localized(args))),
}

const listMarkets: StoreTool = {
  name: 'list_markets',
  title: 'List markets',
  description:
    'List the markets the store sells in. Each names its countries, its currency and its languages, which are the values the other tools accept as country, currency and locale.',
  inputSchema: schema({ locale: LOCALE }),
  call: ({ store }, args) => list(() => store.markets.list(localized(args))),
}

const FULFILLMENT_TYPES = ['shipping', 'pickup', 'pickup_point', 'digital'] as const
type FulfillmentType = (typeof FULFILLMENT_TYPES)[number]

const listDeliveryMethods: StoreTool = {
  name: 'list_delivery_methods',
  title: 'List delivery methods',
  description:
    'List how orders can be delivered: shipping services, in-store pickup, pickup points and digital delivery. What a given order costs to deliver is decided at checkout.',
  inputSchema: schema({
    fulfillment_type: {
      type: 'string',
      description: `Only one kind: ${FULFILLMENT_TYPES.join(', ')}`,
    },
    ...pageParams(MAX_LIMIT),
    locale: LOCALE,
  }),
  call: ({ store }, args) =>
    list(() =>
      store.deliveryMethods.list(
        compact({
          // Anything else matches no delivery method, as the Store API answers it.
          fulfillment_type: text(args.fulfillment_type) as FulfillmentType | undefined,
          limit: limitFor(args.limit, MAX_LIMIT),
          page: pageFor(args.page),
        }),
        localized(args),
      ),
    ),
}

export const STOREFRONT_TOOLS: StoreTool[] = [
  getProductFilters,
  listCategories,
  getCategory,
  listCollections,
  getCollection,
  getStore,
  listPolicies,
  getPolicy,
  listMarkets,
  listDeliveryMethods,
]
