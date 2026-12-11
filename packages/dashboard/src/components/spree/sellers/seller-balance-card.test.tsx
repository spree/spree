import type { Seller, StorePayoutProvider } from '@spree/admin-sdk'
import type { ReactNode } from 'react'
import { renderToStaticMarkup } from 'react-dom/server'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import '../../../i18n-setup'
import { SellerBalanceCard } from './seller-balance-card'

const state = vi.hoisted(() => ({
  provider: undefined as StorePayoutProvider | undefined,
  confirm: vi.fn(async (_options: { message: string }) => false),
  settleClick: undefined as (() => void) | undefined,
  settleDisabled: undefined as boolean | undefined,
  isFetching: false,
  isError: false,
  settle: vi.fn(async (_payoutProvider: string) => ({ data: [] })),
}))

vi.mock('@spree/dashboard-core', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@spree/dashboard-core')>()),
  usePermissions: () => ({ permissions: { can: () => true } }),
  Money: ({ amount }: { amount: string }) => <span>{amount}</span>,
}))
vi.mock('@spree/dashboard-ui', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@spree/dashboard-ui')>()),
  useConfirm: () => state.confirm,
  // The card's only button is Settle; keeping its handler lets the test click it.
  Button: ({
    children,
    onClick,
    disabled,
  }: {
    children: ReactNode
    onClick?: () => void
    disabled?: boolean
  }) => {
    state.settleClick = onClick
    state.settleDisabled = disabled
    return <button type="button">{children}</button>
  },
}))
vi.mock('@tanstack/react-router', () => ({
  Link: ({ children }: { children: ReactNode }) => <a href="/">{children}</a>,
}))
vi.mock('../../../hooks/use-seller-ledger', () => ({
  useSellerBalances: () => ({
    data: {
      data: [
        {
          currency: 'USD',
          settlement_currency: 'USD',
          converted: false,
          balance: '120.00',
          earned: '200.00',
          payable: '120.00',
          paid: '80.00',
          pending: '0.00',
        },
      ],
      meta: { payout_provider: state.provider },
    },
    isFetching: state.isFetching,
    isError: state.isError,
  }),
  useSettleSeller: () => ({ isPending: false, mutateAsync: state.settle }),
}))

const seller = { id: 'seller_1', name: 'Acme Goods' } as Seller

function provider(overrides: Partial<StorePayoutProvider>): StorePayoutProvider {
  return {
    id: 'system',
    name: 'System',
    available: true,
    requires_payout_account: false,
    sends_payouts: false,
    default: true,
    ...overrides,
  }
}

async function settleMessage() {
  renderToStaticMarkup(<SellerBalanceCard seller={seller} />)
  state.settleClick?.()
  await vi.waitFor(() => expect(state.confirm).toHaveBeenCalled())
  return state.confirm.mock.calls[0][0].message
}

describe('settling a seller from the balance card', () => {
  beforeEach(() => {
    state.confirm.mockClear()
    state.confirm.mockResolvedValue(false)
    state.settle.mockClear()
    state.settleClick = undefined
    state.settleDisabled = undefined
    state.isFetching = false
    state.isError = false
  })

  it('tells the operator to pay by bank when the provider only records the payout', async () => {
    state.provider = provider({})

    const message = await settleMessage()

    expect(message).toContain('It does not send the money')
    expect(message).toContain('Acme Goods')
  })

  it('says the money goes to the bank when the provider sends it', async () => {
    state.provider = provider({
      id: 'stripe',
      name: 'Stripe Connect',
      sends_payouts: true,
      default: false,
    })

    const message = await settleMessage()

    expect(message).toContain('up to what Stripe Connect can pay out now')
    expect(message).toContain('sends it to their bank')
    expect(message).not.toContain('does not send')
  })

  // The server refuses when the store has switched provider since, so the one
  // the operator was told about travels with the request.
  it('settles under the provider the operator confirmed', async () => {
    state.provider = provider({ id: 'stripe', name: 'Stripe Connect', sends_payouts: true })
    state.confirm.mockResolvedValue(true)

    await settleMessage()

    await vi.waitFor(() => expect(state.settle).toHaveBeenCalledWith('stripe'))
  })

  // The provider may have changed in settings; the prompt must not describe a
  // cached one while the balances are read again, or after that read fails.
  it.each([
    ['are refetching', { isFetching: true }],
    ['failed to refetch', { isError: true }],
  ])('keeps Settle disabled when the balances %s', (_label, query) => {
    state.provider = provider({})
    Object.assign(state, query)

    renderToStaticMarkup(<SellerBalanceCard seller={seller} />)

    expect(state.settleDisabled).toBe(true)
  })
})
