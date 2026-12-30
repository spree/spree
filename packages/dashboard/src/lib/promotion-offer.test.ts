import type { PreferenceSchema } from '@spree/admin-sdk'
import { describe, expect, it } from 'vitest'
import {
  actionForOffer,
  missingFromOffer,
  type OfferCatalog,
  offerOf,
  scopesOf,
} from './promotion-offer'

const schema = (properties: PreferenceSchema['properties']) =>
  ({ type: 'object', properties }) as PreferenceSchema
const catalog: OfferCatalog = {
  calculators: {
    order: [
      {
        type: 'Spree::Calculator::PerPound',
        schema: schema({ rate: { type: 'string', default: '2' } }),
      },
    ],
    item: [],
  },
  actions: [],
}
const make = (
  offer: Parameters<typeof actionForOffer>[0],
  current?: ReturnType<typeof actionForOffer>,
) => actionForOffer(offer, { current, currency: 'USD', localId: 'draft-1', catalog })

describe('promotion offers', () => {
  it('keeps the percentage when it moves from the order to its items', () => {
    const order = make({ kind: 'percent', scope: 'order' })
    expect(missingFromOffer(order)).toBe('value')
    order.calculator = { ...order.calculator!, preferences: { flat_percent: '15' } }

    const item = make({ kind: 'percent', scope: 'item' }, order)
    expect(item.type).toBe('create_item_adjustments')
    expect(item.calculator).toEqual({
      type: 'percent_on_line_item',
      preferences: { percent: '15' },
    })
    expect(missingFromOffer(item)).toBeNull()
  })

  it('takes tiers off the whole order only', () => {
    expect(scopesOf('tiered_percent')).toEqual(['order'])
    expect(make({ kind: 'tiered_percent', scope: 'item' }).type).toBe('create_adjustment')
  })

  it("offers an extension's calculator with its own settings", () => {
    const action = make({ kind: 'calculator:per_pound' })
    expect(action.calculator).toEqual({ type: 'per_pound', preferences: { rate: '2' } })
    expect(offerOf(action)).toEqual({ kind: 'calculator:per_pound', scope: 'order' })
    expect(scopesOf('calculator:per_pound', catalog)).toEqual(['order'])
  })

  it('needs the value again once it is cleared', () => {
    const action = make({ kind: 'percent', scope: 'order' })
    action.calculator = { ...action.calculator!, preferences: { flat_percent: null } }
    expect(missingFromOffer(action)).toBe('value')
  })

  it('drops the full-priced setting when the discount moves to the whole order', () => {
    const item = make({ kind: 'amount', scope: 'item' })
    const preferences = { amount: '5', currency: 'USD', apply_only_on_full_priced_items: true }
    item.calculator = { ...item.calculator!, preferences }

    const order = make({ kind: 'amount', scope: 'order' }, item)
    expect(order.calculator?.preferences).toEqual({ amount: '5', currency: 'USD' })
  })

  it('needs an item for a free item', () => {
    expect(missingFromOffer(make({ kind: 'free_item' }))).toBe('items')
  })
})
