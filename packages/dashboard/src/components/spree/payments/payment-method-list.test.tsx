import type { PaymentMethod, PaymentMethodType } from '@spree/admin-sdk'
import { renderToStaticMarkup } from 'react-dom/server'
import { describe, expect, it, vi } from 'vitest'
import '../../../i18n-setup'
import { overlappingAccounts, PaymentMethodList } from './payment-method-list'

vi.mock('@spree/dashboard-core', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@spree/dashboard-core')>()),
  usePermissions: () => ({ permissions: { can: () => true } }),
}))
vi.mock('../../../hooks/use-payment-methods', () => ({
  useUpdatePaymentMethod: () => ({ isPending: false, mutate: vi.fn() }),
  usePaymentMethodRuleTypes: () => ({ data: undefined }),
  usePaymentMethodRuleRecordNames: () => ({ data: [] }),
}))

function method(id: string, type: string, name: string, overrides: Record<string, unknown> = {}) {
  return {
    id,
    type,
    name,
    description: null,
    active: true,
    storefront_visible: true,
    third_party: true,
    logo_url: null,
    docs_url: null,
    preferences: {},
    rules: [],
    ...overrides,
  } as unknown as PaymentMethod
}

const providerType = (type: string, label: string) =>
  ({ type, label, third_party: true }) as unknown as PaymentMethodType

function render(methods: PaymentMethod[]) {
  return renderToStaticMarkup(
    <PaymentMethodList
      methods={methods}
      onConfigure={vi.fn()}
      addAccountTypes={[providerType('stripe', 'Stripe'), providerType('bogus', 'Bogus')]}
      onAddAccount={vi.fn()}
    />,
  )
}

describe('the payment methods list', () => {
  it("lists a provider's accounts in one card that offers another", () => {
    const html = render([
      method('pm_1', 'stripe', 'Stripe EU'),
      method('pm_2', 'bogus', 'Credit Card'),
      method('pm_3', 'stripe', 'Stripe US'),
    ])

    expect(html.match(/data-provider="/g)).toHaveLength(2)
    const stripeCard = html.slice(
      html.indexOf('data-provider="stripe"'),
      html.indexOf('data-provider="bogus"'),
    )
    expect(stripeCard).toContain('Stripe EU')
    expect(stripeCard).toContain('Stripe US')
    expect(html.match(/Add another Stripe account/g)).toHaveLength(1)
    expect(stripeCard.indexOf('Add another Stripe account')).toBeGreaterThan(
      stripeCard.indexOf('Stripe US'),
    )
  })

  it("does not repeat the provider's name as a badge", () => {
    expect(render([method('pm_1', 'stripe', 'Stripe 2')]).match(/>Stripe</g)).toBeNull()
  })

  it('never offers another account of a test gateway', () => {
    expect(render([method('pm_1', 'bogus', 'Credit Card')])).not.toContain('Add another')
  })

  it('warns on a card whose accounts can be offered in the same market', () => {
    const html = render([
      method('pm_1', 'stripe', 'Stripe EU'),
      method('pm_2', 'stripe', 'Stripe US', { rules: [inMarkets('mkt_us')] }),
    ])

    expect(html).toContain('Stripe EU and Stripe US can be offered in the same market')
  })
})

const inMarkets = (...ids: string[]) => ({ type: 'market_rule', preferences: { market_ids: ids } })

describe('overlapping provider accounts', () => {
  it('finds two accounts sharing a market, or one offered in every market', () => {
    const eu = method('pm_1', 'stripe', 'EU', { rules: [inMarkets('mkt_de', 'mkt_fr')] })
    const fr = method('pm_2', 'stripe', 'FR', { rules: [inMarkets('mkt_fr')] })
    const everywhere = method('pm_3', 'stripe', 'All')

    expect(overlappingAccounts([eu, fr])?.map((m) => m.id)).toEqual(['pm_1', 'pm_2'])
    expect(overlappingAccounts([eu, everywhere])).toBeDefined()
  })

  it('counts a condition with nothing picked as no condition', () => {
    const anyChannel = method('pm_2', 'stripe', 'Any channel', {
      rules: [{ type: 'channel_rule', preferences: { channel_ids: [] } }],
    })

    expect(overlappingAccounts([method('pm_1', 'stripe', 'All'), anyChannel])).toBeDefined()
  })

  it('counts a company condition open to every buyer as no condition, but not one for company orders', () => {
    const company = (only: boolean) =>
      method('pm_2', 'stripe', 'Companies', {
        rules: [
          { type: 'company_rule', preferences: { company_ids: [], company_orders_only: only } },
        ],
      })
    const all = method('pm_1', 'stripe', 'All')

    expect(overlappingAccounts([all, company(false)])).toBeDefined()
    expect(overlappingAccounts([all, company(true)])).toBeUndefined()
  })

  it('passes accounts with separate markets', () => {
    expect(
      overlappingAccounts([
        method('pm_1', 'stripe', 'EU', { rules: [inMarkets('mkt_de')] }),
        method('pm_2', 'stripe', 'US', { rules: [inMarkets('mkt_us')] }),
      ]),
    ).toBeUndefined()
  })

  it('leaves out accounts checkout cannot offer together or another condition may separate', () => {
    const shared = { rules: [inMarkets('mkt_de')] }
    const eu = method('pm_1', 'stripe', 'EU', shared)

    for (const other of [
      { active: false },
      { storefront_visible: false },
      {
        rules: [
          inMarkets('mkt_de'),
          { type: 'channel_rule', preferences: { channel_ids: ['ch_1'] } },
        ],
      },
      { rules: undefined },
    ]) {
      expect(
        overlappingAccounts([eu, method('pm_2', 'stripe', 'Other', { ...shared, ...other })]),
      ).toBeUndefined()
    }
  })
})
