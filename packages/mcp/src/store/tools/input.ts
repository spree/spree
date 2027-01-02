import { compact, isObject } from '../../json'
import type { Localization } from '../store'
import type { JsonSchema } from './tool'

// The arguments UCP gives every catalog, cart and checkout tool.

/** A country code or name, a language tag: anything longer is not one. */
const CONTEXT_VALUE_LIMIT = 64

export const META_SCHEMA: JsonSchema = {
  type: 'object',
  description: 'UCP request metadata: {"ucp-agent": {"profile": "<your profile URL>"}}.',
  properties: {
    'ucp-agent': { type: 'object', properties: { profile: { type: 'string', format: 'uri' } } },
  },
}

export const CONTEXT_SCHEMA: JsonSchema = {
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
export const SIGNALS_SCHEMA: JsonSchema = {
  type: 'object',
  description: 'Signals about the buyer from the agent platform, keyed by reverse-domain name.',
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

export function contextValue(value: unknown): string | undefined {
  if (typeof value !== 'string' || value.length > CONTEXT_VALUE_LIMIT) return undefined
  const trimmed = value.trim()
  return trimmed === '' ? undefined : trimmed
}
