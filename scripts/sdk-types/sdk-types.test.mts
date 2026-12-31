import assert from 'node:assert/strict'
import { test } from 'node:test'
import { renderEnums } from './enums.mts'
import { renderPreferences } from './preferences.mts'
import { type RailsTables, renderServerPreferences } from './server-preferences.mts'
import { renderWebhookEventSchemas, renderWebhookEventTypes } from './webhook-events.mts'

const SETTINGS = {
  market_ids: { type: 'array', items: { type: 'string', 'x-spree-prefix': 'mkt' }, default: [] },
  // Its default is computed, so it is not declared.
  currency: { type: 'string', format: 'currency' },
  rate: { type: 'string', pattern: '^\\d+$', default: '0' },
  signing_key: { 'x-spree-secret': true },
}

test('types an open list as open, and a closed one as closed', () => {
  const source = renderEnums([
    { name: 'FeeKind', constant: 'FEE_KINDS', closed: false, values: ['duty', 'gift'] },
    { name: 'CartStatus', constant: 'CART_STATUSES', closed: true, values: ['active'] },
  ])

  assert.ok(source.includes("export const FEE_KINDS = ['duty', 'gift'] as const\n"))
  assert.ok(source.includes('export type FeeKind = (typeof FEE_KINDS)[number] | (string & {})\n'))
  assert.ok(source.includes('export type CartStatus = (typeof CART_STATUSES)[number]\n'))
})

test('joins only the status lists into the type of built-in statuses', () => {
  const source = renderEnums([
    { name: 'FeeKind', constant: 'FEE_KINDS', closed: false, values: ['duty'] },
    { name: 'CartStatus', constant: 'CART_STATUSES', closed: true, values: ['active'] },
  ])

  assert.ok(source.endsWith('export type BuiltInStatus =\n  | (typeof CART_STATUSES)[number]\n'))
})

test('maps each webhook event to its payload, and one without a type to a reference', () => {
  const events = [
    { name: 'order.completed', payload: 'Order', deprecated_alias_of: 'order.placed' },
    { name: 'export.ready', credential: true },
  ]
  const types = renderWebhookEventTypes(events)

  assert.ok(types.includes("import type {\n  Order,\n} from '../../types/generated'"))
  assert.ok(
    types.includes(
      "  /** @deprecated Use `order.placed` instead. */\n  'order.completed': Order\n",
    ),
  )
  assert.match(types, /Carries a live credential.*\n {2}'export\.ready': WebhookRecordReference\n/)
  assert.ok(renderWebhookEventSchemas(events).includes("  'order.completed': OrderSchema,\n"))
})

test('types each preference from its schema and imports only what it names', () => {
  const source = renderPreferences([
    {
      name: 'PromotionRule',
      nested: false,
      seller: false,
      types: [
        {
          type: 'item_total',
          name: 'PromotionRuleItemTotalPreferences',
          schema: {
            properties: {
              amount: { type: ['string', 'null'], format: 'money' },
              currency: { type: 'string', format: 'currency' },
              policy: { type: 'string', enum: ['any', 'all'] },
              product_ids: { type: 'array', items: { type: 'string', 'x-spree-prefix': 'prod' } },
            },
          },
        },
        { type: 'first_order', name: 'PromotionRuleFirstOrderPreferences', schema: {} },
      ],
    },
  ])

  assert.ok(source.includes("import type { CurrencyCode } from '@spree/sdk-core'\n"))
  assert.ok(source.includes("import type PromotionRule from './generated/PromotionRule'\n"))
  assert.ok(
    source.includes(`export type PromotionRuleItemTotalPreferences = {
  /** An amount, as an exact decimal string. */
  amount: string | null
  currency: CurrencyCode
  policy: 'any' | 'all'
  /** Prefixed \`prod_\` ids. */
  product_ids: Array<string>
}
`),
  )
  assert.ok(source.includes('PromotionRuleFirstOrderPreferences = Record<string, never>\n'))
  assert.ok(source.includes('Narrowed<PromotionRule, PromotionRulePreferencesMap>\n'))
})

test('types a nested family without importing a resource for it', () => {
  const source = renderPreferences([
    { name: 'DeliveryCalculator', nested: true, seller: true, types: [] },
  ])

  assert.ok(!source.includes('import '))
  assert.ok(source.includes('export interface DeliveryCalculatorPreferencesMap {}\n'))
  assert.ok(source.includes('[Type in keyof DeliveryCalculatorPreferencesMap]: {\n'))
})

test('writes the settings of a server model in camelCase, with their defaults', () => {
  const tables = new Proxy({} as RailsTables, {
    get: (_, table: string) => ({
      model: table.replace(/^spree_/, '').replace(/s$/, ''),
      preferences: table === 'spree_stores' ? SETTINGS : {},
    }),
  })
  const source = renderServerPreferences(tables)['src/settings/schema/preferences.generated.ts']

  assert.ok(
    source.includes(`export const STORE_PREFERENCES = {
  marketIds: { type: 'id', prefix: 'mkt', list: true, default: [] },
  currency: { type: 'currency', nullable: true },
  rate: { type: 'decimal', default: '0' },
  signingKey: { type: 'secret' },
} as const satisfies Declarations
`),
  )
})

test('refuses a setting of a type no reader knows', () => {
  const tables = new Proxy({} as RailsTables, {
    get: () => ({ model: 'store', preferences: { any: { ratio: { type: 'number' } } } }),
  })
  assert.throws(() => renderServerPreferences(tables), /ratio/)
})
