import type { Seller, StorePayoutProvider } from '@spree/admin-sdk'
import {
  DetailList,
  isPositiveMoney,
  Money,
  ReadRow,
  Subject,
  usePermissions,
} from '@spree/dashboard-core'
import {
  Button,
  Card,
  CardAction,
  CardContent,
  CardHeader,
  CardTitle,
  Separator,
  useConfirm,
} from '@spree/dashboard-ui'
import { Link } from '@tanstack/react-router'
import type { TFunction } from 'i18next'
import { useTranslation } from 'react-i18next'
import { useSellerBalances, useSettleSeller } from '../../../hooks/use-seller-ledger'

/**
 * What this seller has earned and what they are still owed, per currency.
 *
 * Nothing is ever converted between currencies, so a seller trading in two
 * has two positions rather than one total. Renders nothing until their first
 * fulfilled sale — an empty card on every new seller would only be noise.
 *
 * A seller whose account settles in another currency has two sides to one
 * position: what the sales were worth, and what their account received once
 * the provider converted. The owed figure is the one a payout can send.
 */
export function SellerBalanceCard({ seller }: { seller: Seller }) {
  const { t } = useTranslation()
  const confirm = useConfirm()
  const { permissions } = usePermissions()
  // The balances carry the payout provider the prompt describes, so settling
  // waits for a fresh read rather than describing one that may have changed.
  const { data, isFetching, isError } = useSellerBalances(seller.id)
  const settle = useSettleSeller(seller.id)

  const balances = data?.data ?? []
  if (!data || balances.length === 0) return null
  const payoutProvider = data.meta.payout_provider

  const owed = balances.some((balance) => isPositiveMoney(balance.balance))
  const canSettle = permissions.can('update', Subject.SellerPayout) && owed

  // Settling moves money, so it is asked for rather than fired from a click.
  async function handleSettle() {
    const ok = await confirm({
      title: t('admin.payouts.settle_confirm.title'),
      message: settleMessage(t, seller.name, payoutProvider),
      confirmLabel: t('admin.payouts.settle'),
    })
    if (!ok) return
    await settle.mutateAsync(payoutProvider.id).catch(() => undefined)
  }

  return (
    <Card>
      <CardHeader>
        <CardTitle>{t('admin.payouts.balance.title')}</CardTitle>
        {canSettle && (
          <CardAction>
            <Button
              size="sm"
              variant="outline"
              disabled={settle.isPending || isFetching || isError}
              onClick={handleSettle}
            >
              {t('admin.payouts.settle')}
            </Button>
          </CardAction>
        )}
      </CardHeader>
      <CardContent className="flex flex-col gap-4">
        {balances.map((balance, index) => (
          <div
            key={`${balance.currency}-${balance.settlement_currency}`}
            className="flex flex-col gap-3"
          >
            {index > 0 && <Separator />}
            <DetailList>
              <ReadRow
                label={t('admin.payouts.balance.owed', { currency: balance.settlement_currency })}
              >
                <span className="font-medium">
                  <Money amount={balance.balance} currency={balance.settlement_currency} />
                </span>
              </ReadRow>
              <ReadRow
                label={
                  balance.converted
                    ? t('admin.payouts.balance.earned_in', { currency: balance.currency })
                    : t('admin.payouts.balance.earned')
                }
              >
                <Money amount={balance.earned} currency={balance.currency} />
              </ReadRow>
              {balance.converted && (
                <ReadRow label={t('admin.payouts.balance.payable')}>
                  <Money amount={balance.payable} currency={balance.settlement_currency} />
                </ReadRow>
              )}
              <ReadRow label={t('admin.payouts.balance.paid')}>
                <Money amount={balance.paid} currency={balance.settlement_currency} />
              </ReadRow>
              <ReadRow label={t('admin.payouts.balance.pending')}>
                <Money amount={balance.pending} currency={balance.currency} />
              </ReadRow>
            </DetailList>
          </div>
        ))}

        <div className="flex gap-4 border-border-subtle border-t pt-3 text-base">
          <Link
            to={'/$storeId/sellers/transfers' as string}
            search={sellerFilter(seller.id, 'seller-transfers')}
          >
            {t('admin.nav.seller_transfers')}
          </Link>
          <Link
            to={'/$storeId/sellers/payouts' as string}
            search={sellerFilter(seller.id, 'seller-payouts')}
          >
            {t('admin.nav.seller_payouts')}
          </Link>
        </div>
      </CardContent>
    </Card>
  )
}

/**
 * What settling does depends on the provider: the built-in one only records
 * the payout and leaves the bank transfer to the operator, while a connected
 * one sends the money itself. The balances carry the provider, so it is known
 * whenever the card shows.
 */
function settleMessage(t: TFunction, name: string, provider: StorePayoutProvider) {
  if (provider.sends_payouts) {
    return t('admin.payouts.settle_confirm.message_provider', { name, provider: provider.name })
  }

  return t('admin.payouts.settle_confirm.message', { name })
}

/**
 * Search params opening a ledger list filtered to one seller.
 *
 * JSON-encoded because that is how the resource table reads filters back off
 * the URL — the same shape `orderGroupSearch` builds for the orders list.
 */
function sellerFilter(sellerId: string, table: string): { filters: string } {
  return {
    filters: JSON.stringify([
      { id: `${table}-seller-${sellerId}`, field: 'seller_name', operator: 'eq', value: sellerId },
    ]),
  }
}
