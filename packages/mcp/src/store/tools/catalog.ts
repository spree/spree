import type { Json } from '../../json'
import { compact, isObject } from '../../json'
import type { Localization, StoreOperations } from '../store'
import type { Capability, UcpMessage, UcpVariant } from '../ucp'
import * as ucp from '../ucp'
import { MAX_PAGE } from './storefront'
import type { JsonSchema, StoreTool, StoreToolContext, StoreToolResult } from './tool'
import { refusalFor } from './tool'

// The UCP catalog tools. Each reads the Store API with the storefront's key,
// so storefront gating, hidden prices and channel scoping apply to an agent
// as they do to the storefront, and answers with UCP objects.

/** What a product needs for an agent to choose and buy a variant of it. */
const PRODUCT_EXPANSIONS = [
  'variants',
  'default_variant',
  'option_types',
  'option_values',
  'categories',
]

/**
 * The sort orders the Store API offers every store, as get_product_filters
 * lists them in sort_options. A store's sortable custom fields add `cf_` ones.
 */
export const SORT_ORDERS = [
  'manual',
  'best_selling',
  'price',
  '-price',
  '-available_on',
  'available_on',
  'name',
  '-name',
] as const

const CUSTOM_FIELD_SORT = /^-?cf_[a-z0-9_]{1,128}$/

function isSortOrder(value: unknown): value is string {
  return (
    typeof value === 'string' &&
    ((SORT_ORDERS as readonly string[]).includes(value) || CUSTOM_FIELD_SORT.test(value))
  )
}

/** A country code or name, a language tag: anything longer is not one. */
const CONTEXT_VALUE_LIMIT = 64

const META_SCHEMA = {
  type: 'object',
  description: 'UCP request metadata: {"ucp-agent": {"profile": "<your profile URL>"}}.',
  properties: {
    'ucp-agent': { type: 'object', properties: { profile: { type: 'string', format: 'uri' } } },
  },
}

const CONTEXT_SCHEMA = {
  type: 'object',
  description:
    'Where and for whom the shopper is buying. address_country (ISO 3166-1 alpha-2) picks the market, with its prices and assortment; language (e.g. "de") the language. currency is used when that market sells in it; otherwise the market\'s own currency is.',
  properties: {
    address_country: { type: 'string' },
    address_region: { type: 'string' },
    postal_code: { type: 'string' },
    language: { type: 'string' },
    currency: { type: 'string' },
    intent: { type: 'string' },
  },
}

// Accepted as the specification describes them and not used yet.
const SIGNALS_SCHEMA = {
  type: 'object',
  description: 'Signals about the buyer from the agent platform, keyed by reverse-domain name.',
}

/** Every UCP tool takes `meta` and `catalog`, the operation's parameters as UCP nests them. */
function catalogSchema(
  description: string,
  properties: Record<string, JsonSchema>,
  required: string[] = [],
): JsonSchema {
  return {
    type: 'object',
    properties: {
      meta: META_SCHEMA,
      catalog: {
        type: 'object',
        description,
        properties: { ...properties, context: CONTEXT_SCHEMA, signals: SIGNALS_SCHEMA },
        required,
      },
    },
    required: ['catalog'],
  }
}

function catalogTool(
  definition: Omit<StoreTool, 'call'> & { capability: Capability },
  answer: (
    catalog: Json,
    input: StoreToolContext,
    capability: Capability,
  ) => Promise<StoreToolResult>,
): StoreTool {
  const { capability, ...rest } = definition
  return {
    ...rest,
    call: async (input, args) => {
      if (!isObject(args.catalog)) return invalidArgument('catalog', capability)
      return answer(args.catalog, input, capability)
    },
  }
}

/**
 * The Store API settings a UCP `context` stands for. The country picks the
 * market, and the market decides the currency: a currency the agent asks for
 * is used only when that market sells in it, which is exactly when it is the
 * market's own. So it is not sent, and the answer is always in the market's
 * currency, as the specification lets the store decide.
 */
export function localization(context: unknown): Localization {
  const given = isObject(context) ? context : {}
  return compact({
    country: contextValue(given.address_country),
    locale: contextValue(given.language),
  })
}

function requestedCurrency(context: unknown): string | undefined {
  return contextValue(isObject(context) ? context.currency : undefined)?.toUpperCase()
}

function contextValue(value: unknown): string | undefined {
  if (typeof value !== 'string' || value.length > CONTEXT_VALUE_LIMIT) return undefined
  const trimmed = value.trim()
  return trimmed === '' ? undefined : trimmed
}

/**
 * The currency the market for this `context` sells in, chosen as the Store
 * API chooses the market it prices a product request in: the shopper's
 * country's market, else the default one. Only a price filter needs it.
 */
async function marketCurrency(
  store: StoreOperations,
  context: unknown,
): Promise<string | undefined> {
  const { country } = localization(context)
  if (country) {
    try {
      const market = await store.markets.resolve(country)
      if (typeof market.currency === 'string') return market.currency
    } catch (caught) {
      // A country no market sells in is priced in the default market. Any
      // other failure leaves the market unknown, so no currency is guessed.
      if (refusalFor(caught).status !== 404) throw caught
    }
  }

  const markets = await store.markets.list()
  const market = markets.data.find((candidate) => candidate.default)
  return typeof market?.currency === 'string' ? market.currency : undefined
}

/** A Store API answer that is a product. An id that names a route of its own, such as `filters`, is not. */
function isProduct(value: unknown): value is Json {
  return isObject(value) && typeof value.id === 'string' && value.id !== ''
}

function invalidArgument(name: string, capability: Capability) {
  return ucp.error(
    'invalid',
    `${name} must be an object, as this tool's input schema describes.`,
    capability,
    {
      severity: 'recoverable',
      path: `$.${name}`,
    },
  )
}

/** The Store API's own refusal, in its own words. A missing record is `not_found`. */
function failure(caught: unknown, capability: Capability) {
  const refusal = refusalFor(caught)
  if (refusal.status === 404) return notFound(capability)
  return ucp.error(refusal.code || 'invalid', refusal.message, capability, {
    severity: 'recoverable',
  })
}

function notFound(capability: Capability) {
  return ucp.error('not_found', 'Nothing with this id is for sale here.', capability)
}

const SEARCH_DEFAULT_LIMIT = 10
const SEARCH_MAX_LIMIT = 50

const searchCatalog = catalogTool(
  {
    capability: 'catalog_search',
    name: 'search_catalog',
    title: 'Search the catalog',
    description:
      "Search the store's products by the shopper's words, categories, price, options such as color or size, and stock, in the order sort names. An empty query lists the catalog. Each product lists the variants that can be bought, with prices in minor units, url, its page on the store, and published_at, when it went on sale. Pass pagination.cursor from the last answer for the next page.",
    inputSchema: catalogSchema('The search: query, filters, pagination and context.', {
      query: { type: 'string', description: 'The shopper\'s words, e.g. "linen shirt".' },
      filters: {
        type: 'object',
        properties: {
          categories: {
            type: 'array',
            items: { type: 'string' },
            description:
              "Category ids (ctg_…), as list_categories returns them and each product's categories[].value.",
          },
          price: {
            type: 'object',
            description: "In minor units of the market's currency.",
            properties: { min: { type: 'integer' }, max: { type: 'integer' } },
          },
          // The store's own filters, which UCP lets a business add.
          collection: {
            type: 'string',
            description:
              "A collection id (coll_…), as list_collections returns it, for its products. Without a sort they come in the merchant's order.",
          },
          options: {
            type: 'array',
            items: { type: 'string' },
            description:
              'Option value ids (optval_…), from the option filters get_product_filters lists, e.g. a color and a size. A product matches when one of its variants has one of the values of each option named.',
          },
          in_stock: {
            type: 'boolean',
            description: 'true for products that can be bought now: in stock or on backorder.',
          },
        },
      },
      // The store's own sort orders, which UCP lets a business add.
      sort: {
        type: 'string',
        description: `The order: ${SORT_ORDERS.join(', ')}, or a custom field's, as get_product_filters lists them in sort_options. -available_on for newest first, price or -price for cheapest or dearest first, best_selling for best sellers when the store has no collection of them. Left out, the store's own order: relevance for a query. A store that hides prices from this shopper ignores a price sort.`,
      },
      pagination: {
        type: 'object',
        properties: {
          cursor: { type: 'string' },
          limit: {
            type: 'integer',
            description: `Default ${SEARCH_DEFAULT_LIMIT}, at most ${SEARCH_MAX_LIMIT}.`,
          },
        },
      },
    }),
  },
  async (catalog, { store }, capability) => {
    const messages: UcpMessage[] = []
    const query = await searchQuery(store, catalog, messages, capability)
    if (!query.ok) return query.answer

    try {
      const response = await store.products.list(query.params as never, query.localization)
      const meta = response.meta ?? {}
      // A page past the last one a cursor can reach would be clamped back to
      // this one, so an agent following it would loop.
      const next =
        typeof meta.next === 'number' && meta.next >= 1 && meta.next <= MAX_PAGE
          ? meta.next
          : undefined
      return compact({
        ucp: ucp.envelope(capability),
        products: response.data.map((product) => ucp.product(product as unknown as Json)),
        pagination: compact({
          has_next_page: next !== undefined,
          cursor: next === undefined ? undefined : String(next),
          total_count: meta.count,
        }),
        messages: messages.length > 0 ? messages : undefined,
      })
    } catch (caught) {
      return failure(caught, capability)
    }
  },
)

type SearchQuery =
  | { ok: true; params: Json; localization: Localization }
  | { ok: false; answer: StoreToolResult }

async function searchQuery(
  store: StoreOperations,
  catalog: Json,
  messages: UcpMessage[],
  capability: Capability,
): Promise<SearchQuery> {
  const pagination = isObject(catalog.pagination) ? catalog.pagination : {}
  const filters = isObject(catalog.filters) ? catalog.filters : {}
  const price = isObject(filters.price) ? filters.price : {}
  const sort = catalog.sort ?? undefined
  if (sort !== undefined && !isSortOrder(sort)) {
    return {
      ok: false,
      answer: ucp.error(
        'invalid',
        `sort must be one of ${SORT_ORDERS.join(', ')}, or a custom field's sort order from get_product_filters' sort_options.`,
        capability,
        { severity: 'recoverable', path: '$.catalog.sort' },
      ),
    }
  }
  const q: Json = {
    search: typeof catalog.query === 'string' && catalog.query !== '' ? catalog.query : undefined,
    in_categories: strings(filters.categories),
    in_collection:
      typeof filters.collection === 'string' && filters.collection !== ''
        ? filters.collection
        : undefined,
    with_option_value_ids: strings(filters.options),
    in_stock: filters.in_stock === true ? true : undefined,
  }
  const query = (currency?: string): SearchQuery => ({
    ok: true,
    params: compact({
      ...compact(q),
      sort,
      page: pageFor(pagination.cursor),
      limit: limitFor(pagination.limit),
      expand: PRODUCT_EXPANSIONS,
    }),
    // Price bounds are in the market's currency, so the search names it: a
    // default currency on the host's client would otherwise replace it.
    localization: compact({ ...localization(catalog.context), currency }),
  })

  const bounds = [price.min, price.max].filter(present)
  if (bounds.length === 0) return query()

  let currency: string | undefined
  try {
    currency = await marketCurrency(store, catalog.context)
  } catch (caught) {
    return { ok: false, answer: failure(caught, capability) }
  }
  if (!currency) {
    return {
      ok: false,
      answer: ucp.error(
        'unsupported',
        'The store sells in no market, so prices cannot be filtered.',
        capability,
      ),
    }
  }

  // UCP reads the bounds in the context's currency. The market sells in
  // another, and the store does not convert, so the filter is left out and
  // the agent is told why.
  const asked = requestedCurrency(catalog.context)
  if (asked && asked !== currency) {
    messages.push({
      type: 'info',
      code: 'filter_not_applied',
      path: '$.catalog.filters.price',
      content: `Prices here are in ${currency}, not ${asked}, so the price filter was not applied.`,
    })
    return query()
  }

  q.price_gte = present(price.min) ? ucp.major(price.min, currency) : undefined
  q.price_lte = present(price.max) ? ucp.major(price.max, currency) : undefined
  if ([q.price_gte, q.price_lte].filter((bound) => bound !== undefined).length !== bounds.length) {
    return {
      ok: false,
      answer: ucp.error(
        'invalid',
        'price.min and price.max are whole numbers in minor units, e.g. 2500 for 25.00.',
        capability,
        { severity: 'recoverable', path: '$.catalog.filters.price' },
      ),
    }
  }
  return query(currency)
}

// What Ruby's `present?` counted: anything but nothing, an empty string, false or an empty list.
function present(value: unknown): boolean {
  if (value == null || value === false) return false
  if (typeof value === 'string') return value.trim() !== ''
  if (Array.isArray(value)) return value.length > 0
  if (isObject(value)) return Object.keys(value).length > 0
  return true
}

function strings(value: unknown): string[] | undefined {
  const values = Array.isArray(value)
    ? value.filter((item): item is string => typeof item === 'string')
    : []
  return values.length > 0 ? values : undefined
}

/** The cursor is the Store API's next page number. */
function pageFor(cursor: unknown): number {
  return typeof cursor === 'string' && /^\d{1,5}$/.test(cursor)
    ? Math.min(Math.max(Number.parseInt(cursor, 10), 1), MAX_PAGE)
    : 1
}

function limitFor(limit: unknown): number {
  return Number.isInteger(limit)
    ? Math.min(Math.max(limit as number, 1), SEARCH_MAX_LIMIT)
    : SEARCH_DEFAULT_LIMIT
}

/** The specification asks a store to take at least this many. */
const MAX_IDS = 10

const lookupCatalog = catalogTool(
  {
    capability: 'catalog_lookup',
    name: 'lookup_catalog',
    title: 'Look up products',
    description: `Read up to ${MAX_IDS} products at once by product id, variant id or handle. A variant id answers with that variant; a product id or handle with the product's featured variant. Each variant's inputs say which id it matched. Prices are in minor units.`,
    inputSchema: catalogSchema(
      'The ids to look up.',
      { ids: { type: 'array', items: { type: 'string' }, description: `1 to ${MAX_IDS} ids.` } },
      ['ids'],
    ),
  },
  async (catalog, { store }, capability) => {
    const ids = [...new Set((strings(catalog.ids) ?? []).filter((id) => id.trim() !== ''))]
    if (ids.length === 0 || ids.length > MAX_IDS) {
      return ucp.error('invalid', `Send between 1 and ${MAX_IDS} ids.`, capability, {
        severity: 'recoverable',
        path: '$.catalog.ids',
      })
    }

    // One read for every id: the Store API resolves each the way get_product
    // does, straight from the database, and says which product each found.
    let response: Awaited<ReturnType<StoreOperations['products']['list']>>
    try {
      response = await store.products.list(
        { ids, expand: PRODUCT_EXPANSIONS },
        localization(catalog.context),
      )
    } catch (caught) {
      return failure(caught, capability)
    }

    const matched = isObject(response.meta?.ids) ? response.meta.ids : {}
    const found = new Map<string, { json: Json; inputs: string[] }>()
    for (const json of response.data as unknown as Json[]) {
      if (isProduct(json)) found.set(json.id as string, { json, inputs: [] })
    }
    const missing: string[] = []
    for (const id of ids) {
      const entry = found.get(String(matched[id]))
      if (entry) entry.inputs.push(id)
      else missing.push(id)
    }

    return compact({
      ucp: ucp.envelope(capability),
      products: [...found.values()]
        .filter(({ inputs }) => inputs.length > 0)
        .map(({ json, inputs }) => matchedProduct(json, inputs)),
      messages:
        missing.length > 0
          ? missing.map((id) => ({ type: 'info', code: 'not_found', content: id }))
          : undefined,
    })
  },
)

/**
 * Only the variants an id matched, each saying which: a variant id matches
 * its variant exactly, and a product id or handle features the product's
 * first variant.
 */
function matchedProduct(json: Json, inputs: string[]) {
  const variants = ucp.productVariants(json)
  const featured = inputs.filter((input) => !variants.some((variant) => variant.id === input))

  const matched = variants.flatMap((variant, index) => {
    const matches: NonNullable<UcpVariant['inputs']> = inputs
      .filter((input) => input === variant.id)
      .map((input) => ({ id: input, match: 'exact' }))
    if (index === 0)
      matches.push(...featured.map((input) => ({ id: input, match: 'featured' as const })))
    return matches.length > 0 ? [{ ...variant, inputs: matches }] : []
  })

  return ucp.product(json, matched)
}

const getProduct = catalogTool(
  {
    capability: 'catalog_lookup',
    name: 'get_product',
    title: 'Get a product',
    description:
      'Read one product in full by its id, a variant\'s id or its handle, with its options and every variant that can be bought. Prices are in minor units. Pass selected options, e.g. [{"name": "Color", "label": "Blue"}], to list the matching variants first.',
    inputSchema: catalogSchema(
      'The product to read.',
      {
        id: {
          type: 'string',
          description: 'A product id (prod_…), a variant id (variant_…) or a handle.',
        },
        selected: {
          type: 'array',
          description: 'Options the shopper chose, which put the variants that have them first.',
          items: {
            type: 'object',
            properties: { name: { type: 'string' }, label: { type: 'string' } },
          },
        },
      },
      ['id'],
    ),
  },
  async (catalog, { store }, capability) => {
    const id = catalog.id
    if (typeof id !== 'string') {
      return ucp.error('not_found', 'Send the id of a product to read.', capability, {
        path: '$.catalog.id',
      })
    }

    let product: unknown
    try {
      product = await store.products.get(
        id,
        { expand: PRODUCT_EXPANSIONS },
        localization(catalog.context),
      )
    } catch (caught) {
      return failure(caught, capability)
    }
    if (!isProduct(product)) return notFound(capability)

    return {
      ucp: ucp.envelope(capability),
      product: ucp.product(product, ordered(ucp.productVariants(product), id, catalog.selected)),
    }
  },
)

/**
 * The variant the id named first, then those with the most of the chosen
 * options: the specification makes the first variant the one to feature.
 */
function ordered(variants: UcpVariant[], id: string, selected: unknown): UcpVariant[] {
  const chosen = (Array.isArray(selected) ? selected : [])
    .filter(isObject)
    .map((option) => [option.name, option.label])

  return variants
    .map((variant, index) => {
      const matches = (variant.options ?? []).filter((option) =>
        chosen.some(([name, label]) => name === option.name && label === option.label),
      ).length
      return { variant, key: [variant.id === id ? 0 : 1, -matches, index] }
    })
    .sort((a, b) => a.key[0] - b.key[0] || a.key[1] - b.key[1] || a.key[2] - b.key[2])
    .map(({ variant }) => variant)
}

export const CATALOG_TOOLS: StoreTool[] = [searchCatalog, lookupCatalog, getProduct]
