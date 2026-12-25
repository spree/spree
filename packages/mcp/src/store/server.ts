import type { CallToolResult, Tool } from '@modelcontextprotocol/server'
import { INVALID_PARAMS, ProtocolError, Server } from '@modelcontextprotocol/server'
import type { Json } from '../json'
import { isObject } from '../json'
import { VERSION } from '../version'
import { defaultStoreTools } from './tools/define'
import type {
  JsonSchema,
  StorefrontLinks,
  StoreTool,
  StoreToolContext,
  StoreToolResult,
} from './tools/tool'
import { isSpreeError, refusalFor } from './tools/tool'

const TOOL_FAILED = 'This tool failed on the store. Try again later, or carry on without it.'

const BUILT_IN_TOOLS: ReadonlySet<StoreTool> = new Set(defaultStoreTools)

/** What the model is told about this server at discovery. No feedback tool is offered: anyone could flood it. */
export const INSTRUCTIONS = `This server is one store, used on behalf of a shopper. It
speaks the Universal Commerce Protocol (UCP).

search_catalog finds products by the shopper's words, categories, a
collection, price, option values such as a color or size, and stock,
sorted as sort names: -available_on for the newest, best_selling for
best sellers. lookup_catalog reads several products by product or variant
id, and get_product reads one in full with every variant. Each takes
a catalog object; its context names the shopper's country
(address_country) and language, which select the market whose prices
and assortment apply. Amounts in these tools are integers in the
currency's minor units. A product's url is its page on the store.

list_categories and list_collections show how the store is
organized; a category's or collection's products are a search_catalog
with filters.categories or filters.collection; get_product_filters names the options a search can be
narrowed by, and the option value ids filters.options takes. get_store, list_policies, list_markets and
list_delivery_methods answer questions about the store, its returns,
where it sells and how orders arrive. Their prices are decimal
strings, as the store's own API gives them.

To buy, put variant ids from the catalog tools in create_checkout, or in
create_cart while the shopper is still choosing. The id in the answer is
the only key to that cart: keep it for every later call, and never show it
to anyone but the shopper. A cart and its checkout share one id. An update
replaces the whole list of lines, so send every line to keep.

A checkout also takes the buyer's email, the shipping address, discount
codes and a delivery option for each group of items. While its status is
incomplete, its messages say what is missing and where to put it. Ask the
shopper for these details; never invent them.

When the status is ready_for_complete, show the shopper the total and ask
them to confirm. Then complete_checkout pays with one instrument from a
handler in ucp.payment_handlers and places the order. Never send a card
number. After complete_in_progress, read get_checkout; do not pay again.
When the status is requires_escalation, give the shopper the
checkout's continue_url: they finish on the store's own checkout, where
what you saved is filled in. They can also go there earlier and enter the
rest themselves. Once they continue there the checkout is theirs, and its
id answers not_found here.
This server cannot see anyone's account.
`

/** What the model is told when the host changed the tool list, which INSTRUCTIONS would describe wrongly. */
export const CUSTOM_INSTRUCTIONS = `This server is one store's, used on behalf of a shopper. The tools the
Universal Commerce Protocol (UCP) names, such as search_catalog, follow
the specification. Each tool's description says what it does.
`

function instructionsFor(tools: readonly StoreTool<never>[]): string {
  const unchanged =
    tools.length === defaultStoreTools.length &&
    tools.every((tool) => BUILT_IN_TOOLS.has(tool as StoreTool))
  return unchanged ? INSTRUCTIONS : CUSTOM_INSTRUCTIONS
}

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

/** The hints for a tool that changes something. An update destroys too: it removes the lines it leaves out. */
const EFFECTS = {
  create: { ...READ_ONLY, readOnlyHint: false, idempotentHint: false },
  update: { ...READ_ONLY, readOnlyHint: false, destructiveHint: true },
  delete: { ...READ_ONLY, readOnlyHint: false, destructiveHint: true },
}

function annotationsFor(tool: StoreTool<never>): Tool['annotations'] {
  if (tool.effect) return EFFECTS[tool.effect]
  // A custom tool that states no effect may still write, through the host's own endpoints.
  return BUILT_IN_TOOLS.has(tool as StoreTool) ? READ_ONLY : undefined
}

/**
 * A protocol server for one request. `callFor` gives a tool call what depends
 * on the `meta` it carries: its Store API operations and the agent's profile.
 */
export function buildServer<Context>(
  callFor: (meta?: Json) => Pick<StoreToolContext, 'store' | 'agentProfile'>,
  storeName: string | undefined,
  tools: readonly StoreTool<Context>[],
  context: Context,
  signal: AbortSignal,
  links: StorefrontLinks,
): Server {
  const canComplete = tools.some((tool) => tool.name === 'complete_checkout')
  const server = new Server(
    {
      name: 'spree-store',
      title: storeName ? `${storeName} (Spree store)` : 'Spree store',
      version: VERSION,
    },
    { capabilities: { tools: {} }, instructions: instructionsFor(tools) },
  )

  server.setRequestHandler('tools/list', () => ({
    tools: tools.map(
      (tool): Tool => ({
        name: tool.name,
        title: tool.title,
        description: tool.description,
        inputSchema: tool.inputSchema as Tool['inputSchema'],
        annotations: annotationsFor(tool),
      }),
    ),
  }))

  server.setRequestHandler('tools/call', async (request) => {
    const { name } = request.params
    const tool = tools.find((candidate) => candidate.name === name)
    // A protocol error, as for any unknown method: there is no such tool to refuse with.
    if (!tool) throw new ProtocolError(INVALID_PARAMS, `Unknown tool: ${name}`, { name })

    const args: Json = isObject(request.params.arguments) ? request.params.arguments : {}
    const mismatch = argumentMismatch(tool.inputSchema, args)
    if (mismatch) return errorResult(mismatch)

    const meta = isObject(args.meta) ? args.meta : undefined
    let answer: StoreToolResult
    try {
      answer = await tool.call(
        { ...callFor(meta), meta, context, signal, canComplete, ...links },
        args,
      )
    } catch (caught) {
      // Only the host's code throws, in a custom tool: the
      // package's own tools turn every failure into an answer.
      if (isSpreeError(caught)) return errorResult(refusalFor(caught).message)
      console.error(`@spree/mcp: the tool ${tool.name} failed`, caught)
      return errorResult(TOOL_FAILED)
    }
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
function toResult(answer: StoreToolResult): CallToolResult {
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
