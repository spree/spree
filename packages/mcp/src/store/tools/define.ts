import { z } from 'zod'
import type { Json } from '../../json'
import { isObject } from '../../json'
import { CART_TOOLS } from './cart'
import { CATALOG_TOOLS } from './catalog'
import { STOREFRONT_TOOLS } from './storefront'
import type { JsonSchema, StoreTool, StoreToolContext, StoreToolResult } from './tool'

/** Every tool the package offers, in the order an agent is shown them. */
export const defaultStoreTools: readonly StoreTool[] = Object.freeze([
  ...CATALOG_TOOLS,
  ...CART_TOOLS,
  ...STOREFRONT_TOOLS,
])

const TOOL_NAME = /^[a-z][a-z0-9]*(?:_[a-z0-9]+)*$/
/** The longest name MCP clients are known to accept. */
const MAX_NAME_LENGTH = 64

export interface StoreToolDefinition<Input extends z.ZodObject, Context = unknown> {
  /** The tool's name, in `snake_case`. */
  name: string
  /** A display name, for clients that show one. */
  title?: string
  /** What the tool does and when to use it: this is how the agent learns it. */
  description: string
  /** The tool's arguments, as a Zod object schema. */
  input: Input
  /**
   * Runs the tool. `ctx.store` holds the Store API operations, already
   * carrying the agent's address and the request's deadline. Return an object;
   * one with an `error` string is a refusal the agent reads and corrects.
   */
  handler(
    ctx: StoreToolContext<Context>,
    input: z.output<Input>,
  ): StoreToolResult | Promise<StoreToolResult>
}

/**
 * A store tool of your own, for `createStoreMcpHandler`'s `tools`. The agent
 * is shown the JSON Schema of `input`, and `handler` receives the arguments
 * once `input` has parsed them.
 */
export function defineStoreTool<Input extends z.ZodObject, Context = unknown>(
  definition: StoreToolDefinition<Input, Context>,
): StoreTool<Context> {
  const { name, title, description, input, handler } = definition
  if (typeof name !== 'string' || !TOOL_NAME.test(name) || name.length > MAX_NAME_LENGTH) {
    throw new TypeError(
      `@spree/mcp: the tool name ${JSON.stringify(name)} must be snake_case, up to ${MAX_NAME_LENGTH} characters.`,
    )
  }
  if (typeof description !== 'string' || description.trim() === '') {
    throw new TypeError(`@spree/mcp: the tool ${name} needs a description.`)
  }
  if (!(input instanceof z.ZodObject)) {
    throw new TypeError(`@spree/mcp: the tool ${name} needs a Zod object schema as its input.`)
  }

  const inputSchema = z.toJSONSchema(input, { io: 'input', unrepresentable: 'any' }) as JsonSchema
  delete inputSchema.$schema

  return {
    name,
    title,
    description,
    inputSchema,
    async call(ctx, args) {
      const parsed = input.safeParse(withoutNulls(args))
      if (!parsed.success) return { error: argumentError(parsed.error) }
      return handler(ctx, parsed.data)
    },
  }
}

/**
 * Refuses a tool list a host got wrong, when the handler is created rather
 * than when an agent first calls.
 */
export function checkTools(tools: readonly StoreTool[]): void {
  if (!Array.isArray(tools)) throw new TypeError('@spree/mcp: tools must be an array.')

  const seen = new Set<string>()
  for (const tool of tools) {
    if (!isObject(tool) || typeof tool.name !== 'string' || typeof tool.call !== 'function') {
      throw new TypeError(
        '@spree/mcp: every entry in tools must be a store tool, from defineStoreTool.',
      )
    }
    if (seen.has(tool.name)) {
      throw new TypeError(`@spree/mcp: two tools are named ${tool.name}. Leave one out.`)
    }
    seen.add(tool.name)
  }
}

/** A null argument is read as left out, as many models send one for an optional argument. */
function withoutNulls(args: Json): Json {
  return Object.fromEntries(Object.entries(args).filter(([, value]) => value !== null))
}

function argumentError(error: z.ZodError): string {
  const problems = error.issues.slice(0, 5).map((issue) => {
    const path = issue.path.map(String).join('.')
    return path ? `${path}: ${issue.message}` : issue.message
  })
  return `These arguments do not fit this tool's input schema. ${problems.join('; ')}.`
}
