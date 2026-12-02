import type { Market, TaxProviderOption } from '@spree/admin-sdk'
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import type { ReactNode } from 'react'
import { renderToStaticMarkup } from 'react-dom/server'
import { useForm } from 'react-hook-form'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import '../../../i18n-setup'
import { TaxProviderField } from '../tax-provider-field'
import { TaxProviderSummary } from './market-tax-providers'
import { TaxIntegrationPromo } from './tax-integrations'

const state = vi.hoisted(() => ({
  providers: [] as unknown[],
  integrations: [] as unknown[],
  markets: [] as unknown[],
  can: true,
}))

vi.mock('@spree/dashboard-core', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@spree/dashboard-core')>()),
  usePermissions: () => ({ permissions: { can: () => state.can } }),
  useResourceKey: (...parts: string[]) => parts,
}))
vi.mock('@tanstack/react-router', () => ({
  Link: ({ children }: { children: ReactNode }) => <a href="/markets">{children}</a>,
  useParams: () => ({ storeId: 'store_1' }),
}))
vi.mock('../../../hooks/use-tax-rates', () => ({
  useTaxProviders: () => ({ data: { data: state.providers }, isLoading: false }),
}))
vi.mock('../../../hooks/use-markets', () => ({
  useAllMarkets: () => ({ markets: state.markets, isLoading: false }),
}))
vi.mock('../../../hooks/use-integrations', () => ({
  useIntegrationTypes: () => ({
    data: {
      data: [
        {
          type: 'avalara',
          name: 'Avalara AvaTax',
          group: 'tax',
          description: 'Calculate sales tax through Avalara.',
          logo_url: null,
        },
        {
          type: 'easy_post',
          name: 'EasyPost',
          group: 'shipping',
          description: null,
          logo_url: null,
        },
      ],
    },
  }),
  useIntegrations: () => ({ data: { data: state.integrations } }),
}))

const internal = {
  id: 'internal',
  name: 'Spree tax rates',
  available: true,
  default: true,
  unsupported_capabilities: [{ key: 'us_local_tax', label: 'US local tax' }],
  setup_issues: [],
} as unknown as TaxProviderOption

const avalara = (available: boolean) =>
  ({
    id: 'avalara',
    name: 'Avalara AvaTax',
    available,
    default: false,
    unsupported_capabilities: [],
    setup_issues: [],
  }) as unknown as TaxProviderOption

const market = (name: string, taxProvider = '') => ({ name, tax_provider: taxProvider }) as Market

function wrap(node: ReactNode) {
  return renderToStaticMarkup(
    <QueryClientProvider client={new QueryClient()}>{node}</QueryClientProvider>,
  )
}

function Field({ taxProvider = '' }: { taxProvider?: string }) {
  const form = useForm<{ tax_provider?: string }>({ defaultValues: { tax_provider: taxProvider } })
  return <TaxProviderField form={form} />
}

beforeEach(() => {
  state.providers = [internal, avalara(false)]
  state.integrations = []
  state.markets = [market('Europe')]
  state.can = true
})

describe('the Taxes page promotion', () => {
  it('offers to connect an installed tax service a market could use', () => {
    const html = wrap(<TaxIntegrationPromo />)

    expect(html).toContain('Calculate tax automatically with Avalara AvaTax')
    expect(html).toContain('Calculate sales tax through Avalara.')
    expect(html).not.toContain('EasyPost')
  })

  it('says in the summary when a connected service is unused', () => {
    state.providers = [internal, avalara(true)]
    state.integrations = [{ id: 'int_1', type: 'avalara', active: true }]

    expect(wrap(<TaxIntegrationPromo />)).toBe('')
    expect(wrap(<TaxProviderSummary />)).toContain(
      'Avalara AvaTax is connected, but no market uses it yet',
    )
  })

  it('stays away when every market already uses the service', () => {
    state.providers = [internal, avalara(true)]
    state.integrations = [{ id: 'int_1', type: 'avalara', active: true }]
    state.markets = [market('Europe', 'avalara')]

    expect(wrap(<TaxIntegrationPromo />)).toBe('')
  })

  it('is hidden from staff who cannot connect integrations', () => {
    state.can = false

    expect(wrap(<TaxIntegrationPromo />)).toBe('')
  })
})

describe("the market's tax engine field", () => {
  it('offers to connect a service that handles what the built-in engine cannot', () => {
    const html = wrap(<Field />)

    expect(html).toContain('Avalara AvaTax handles all of these.')
    expect(html).toContain('Connect Avalara AvaTax')
  })

  it('offers to switch to a service already connected', () => {
    state.providers = [internal, avalara(true)]
    state.integrations = [{ id: 'int_1', type: 'avalara', active: true }]

    expect(wrap(<Field />)).toContain('Use Avalara AvaTax')
  })

  it('offers nothing once the market uses the service', () => {
    state.providers = [internal, avalara(true)]

    expect(wrap(<Field taxProvider="avalara" />)).not.toContain('handles all of these')
  })
})
