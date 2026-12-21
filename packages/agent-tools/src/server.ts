import type { CallToolResult, Tool } from '@modelcontextprotocol/server'
import { INVALID_PARAMS, ProtocolError, Server } from '@modelcontextprotocol/server'
import type { Json } from './json'
import { isObject } from './json'
import type { StoreOperations } from './store'
import { CATALOG_TOOLS } from './tools/catalog'
import { STOREFRONT_TOOLS } from './tools/storefront'
import type { AgentTool, JsonSchema, ToolAnswer } from './tools/tool'
import { VERSION } from './version'

/** Every tool a shopper's agent is offered. Each one only reads. */
export const TOOLS: AgentTool[] = [...CATALOG_TOOLS, ...STOREFRONT_TOOLS]

/** What the model is told about this server at discovery. No feedback tool is offered: anyone could flood it. */
export const INSTRUCTIONS = `This server is one store's catalog, read on behalf of a shopper. It
speaks the Universal Commerce Protocol (UCP).

search_catalog finds products by the shopper's words, categories,
price, option values such as a color or size, and stock. lookup_catalog reads several products by product or variant
id, and get_product reads one in full with every variant. Each takes
a catalog object; its context names the shopper's country
(address_country) and language, which select the market whose prices
and assortment apply. Amounts in these tools are integers in the
currency's minor units. A product's url is its page on the store.

list_categories and list_collections show how the store is
organized; get_product_filters names the options a search can be
narrowed by, and the option value ids filters.options takes. get_store, list_policies, list_markets and
list_delivery_methods answer questions about the store, its returns,
where it sells and how orders arrive. Their prices are decimal
strings, as the store's own API gives them.

This server only reads. It cannot add to a cart, place an order or
see anyone's account, so send the shopper to the product's url to buy.
`

/**
 * Clients that gate confirmation on annotations need every hint set: the
 * protocol defaults `destructiveHint` and `openWorldHint` to true, so a tool
 * that says nothing would be confirmed like a deletion.
 */
const READ_ONLY = {
  readOnlyHint: true,
  destructiveHint: false,
  idempotentHint: true,
  openWorldHint: false,
}

/** A protocol server for one request, offering the store tools over the given operations. */
export function buildServer(store: StoreOperations, storeName: string | undefined): Server {
  const server = new Server(
    {
      name: 'spree-store',
      title: storeName ? `${storeName} (Spree store)` : 'Spree store',
      version: VERSION,
    },
    { capabilities: { tools: {} }, instructions: INSTRUCTIONS },
  )

  server.setRequestHandler('tools/list', () => ({
    tools: TOOLS.map(
      (tool): Tool => ({
        name: tool.name,
        title: tool.title,
        description: tool.description,
        inputSchema: tool.inputSchema as Tool['inputSchema'],
        annotations: READ_ONLY,
      }),
    ),
  }))

  server.setRequestHandler('tools/call', async (request) => {
    const { name } = request.params
    const tool = TOOLS.find((candidate) => candidate.name === name)
    // A protocol error, as for any unknown method: there is no such tool to refuse with.
    if (!tool) throw new ProtocolError(INVALID_PARAMS, `Unknown tool: ${name}`, { name })

    const args: Json = isObject(request.params.arguments) ? request.params.arguments : {}
    const mismatch = argumentMismatch(tool.inputSchema, args)
    if (mismatch) return errorResult(mismatch)

    const answer = await tool.call(
      {
        store,
        meta: isObject(args.meta) ? args.meta : undefined,
        context:
          isObject(args.catalog) && isObject(args.catalog.context)
            ? args.catalog.context
            : undefined,
      },
      args,
    )
    return server.projectCallToolResult(toResult(answer), undefined)
  })

  return server
}

/**
 * A refusal comes back as a tool error, which the model reads and corrects
 * itself by, rather than a protocol error, which it never sees. Everything
 * else travels whole in the text, which is what the model reads, and as
 * structured content.
 */
function toResult(answer: ToolAnswer): CallToolResult {
  if (typeof answer.error === 'string') return errorResult(answer.error)

  return {
    content: [{ type: 'text', text: JSON.stringify(answer) }],
    structuredContent: answer,
    isError: false,
  }
}

function errorResult(text: string): CallToolResult {
  return { content: [{ type: 'text', text }], isError: true }
}

/**
 * What is wrong with the arguments, checked against the tool's schema before
 * it runs: a missing or unknown argument, or one of the wrong type. Naming
 * it lets the model retry correctly. Nested values are each tool's to read.
 */
export function argumentMismatch(schema: JsonSchema, args: Json): string | undefined {
  const properties = isObject(schema.properties) ? schema.properties : {}
  const required = Array.isArray(schema.required) ? (schema.required as string[]) : []

  const missing = required.filter((name) => args[name] === undefined || args[name] === null)
  if (missing.length > 0)
    return `Missing argument${missing.length > 1 ? 's' : ''}: ${missing.join(', ')}.`

  const unknown = Object.keys(args).filter((name) => !(name in properties))
  if (unknown.length > 0)
    return `Unknown argument${unknown.length > 1 ? 's' : ''}: ${unknown.join(', ')}.`

  for (const [name, value] of Object.entries(args)) {
    const declared = properties[name]
    const type = isObject(declared) ? declared.type : undefined
    // A null optional argument is read as left out, as many models send one.
    if (value === null || typeof type !== 'string' || matchesType(value, type)) continue

    const article = /^[aeiou]/.test(type) ? 'an' : 'a'
    return `${name} must be ${article} ${type}, as this tool's input schema describes.`
  }
  return undefined
}

function matchesType(value: unknown, type: string): boolean {
  switch (type) {
    case 'object':
      return isObject(value)
    case 'array':
      return Array.isArray(value)
    case 'integer':
      return Number.isInteger(value)
    case 'number':
      return typeof value === 'number'
    default:
      return typeof value === type
  }
}
