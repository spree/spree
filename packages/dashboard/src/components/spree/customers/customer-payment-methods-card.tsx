import type { CreditCard, Customer, PaymentSource } from '@spree/admin-sdk'
import {
  Badge,
  Card,
  CardContent,
  cardBrandLabel,
  Empty,
  EmptyHeader,
  EmptyMedia,
  EmptyTitle,
  PaymentIcon,
  RelativeTime,
  Section,
  SectionHeader,
  SectionTitle,
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
  walletLabel,
} from '@spree/dashboard-ui'
import { CreditCardIcon } from '@spree/dashboard-ui/icons'
import { useTranslation } from 'react-i18next'
import { useCustomerCreditCards, useCustomerPaymentSources } from '../../../hooks/use-customers'

type Saved = { kind: 'card'; record: CreditCard } | { kind: 'source'; record: PaymentSource }

/** A card is good through the last day of its expiry month. */
export function cardExpired(card: Pick<CreditCard, 'month' | 'year'>, now = new Date()) {
  return card.year * 12 + card.month < now.getFullYear() * 12 + now.getMonth() + 1
}

/** The cards and other ways to pay the customer saved at checkout. */
export function CustomerPaymentMethodsCard({ customer }: { customer: Customer }) {
  const { t } = useTranslation()
  const cards = useCustomerCreditCards(customer.id)
  const sources = useCustomerPaymentSources(customer.id)

  const saved: Saved[] = [
    ...(cards.data?.data ?? []).map((record) => ({ kind: 'card' as const, record })),
    ...(sources.data?.data ?? []).map((record) => ({ kind: 'source' as const, record })),
  ]
  const count = (cards.data?.meta.count ?? 0) + (sources.data?.meta.count ?? 0)

  return (
    <Section>
      <SectionHeader>
        <SectionTitle>
          <CreditCardIcon />
          {t('admin.customers.detail.payment_methods.title')}
          {count > 0 && <Badge variant="outline">{count}</Badge>}
        </SectionTitle>
      </SectionHeader>
      <Card>
        {saved.length === 0 ? (
          <CardContent>
            <Empty className="p-4">
              <EmptyHeader>
                <EmptyMedia variant="icon">
                  <CreditCardIcon />
                </EmptyMedia>
                <EmptyTitle>
                  {cards.isPending || sources.isPending
                    ? t('admin.common.loading')
                    : t('admin.customers.detail.payment_methods.empty')}
                </EmptyTitle>
              </EmptyHeader>
            </Empty>
          </CardContent>
        ) : (
          <CardContent className="p-0">
            <Table roundedTop>
              <TableHeader>
                <TableRow>
                  <TableHead>{t('admin.customers.detail.payment_methods.table.method')}</TableHead>
                  <TableHead>{t('admin.customers.detail.payment_methods.table.expires')}</TableHead>
                  <TableHead>{t('admin.customers.detail.payment_methods.table.saved')}</TableHead>
                </TableRow>
              </TableHeader>
              <TableBody>
                {saved.map((item) => (
                  <TableRow key={item.record.id} data-testid="customer-payment-method-row">
                    {item.kind === 'card' ? (
                      <CardCells card={item.record} />
                    ) : (
                      <SourceCells source={item.record} />
                    )}
                    <TableCell className="text-muted-foreground">
                      <RelativeTime iso={item.record.created_at} />
                    </TableCell>
                  </TableRow>
                ))}
              </TableBody>
            </Table>
          </CardContent>
        )}
      </Card>
    </Section>
  )
}

function CardCells({ card }: { card: CreditCard }) {
  const { t } = useTranslation()
  const brand = cardBrandLabel(card.brand) ?? t('admin.orders.detail.payments_table.card')
  const expired = cardExpired(card)

  return (
    <>
      <TableCell>
        <div className="flex items-center gap-3">
          <PaymentIcon name={card.brand} fallback={<CreditCardIcon />} className="h-6" />
          <div className="flex min-w-0 flex-col">
            <span className="flex items-center gap-2 font-medium">
              {card.last4 ? `${brand} •••• ${card.last4}` : brand}
              {card.default && (
                <Badge variant="secondary">
                  {t('admin.customers.detail.payment_methods.default')}
                </Badge>
              )}
            </span>
            {(card.name || card.wallet_type) && (
              <span className="truncate text-muted-foreground text-sm">
                {[card.name, card.wallet_type && walletLabel(card.wallet_type)]
                  .filter(Boolean)
                  .join(' · ')}
              </span>
            )}
          </div>
        </div>
      </TableCell>
      <TableCell className="tabular-nums">
        <span className="flex items-center gap-2">
          {`${String(card.month).padStart(2, '0')}/${card.year}`}
          {expired && (
            <Badge variant="destructive">
              {t('admin.customers.detail.payment_methods.expired')}
            </Badge>
          )}
        </span>
      </TableCell>
    </>
  )
}

function SourceCells({ source }: { source: PaymentSource }) {
  return (
    <>
      <TableCell>
        <div className="flex items-center gap-3">
          <PaymentIcon name={source.type} fallback={<CreditCardIcon />} className="h-6" />
          <span className="font-medium">{source.display_name}</span>
        </div>
      </TableCell>
      <TableCell className="text-muted-foreground">—</TableCell>
    </>
  )
}
