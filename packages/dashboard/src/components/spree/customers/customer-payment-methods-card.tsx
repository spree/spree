import type { CreditCard, Customer, PaymentMethod, PaymentSource } from '@spree/admin-sdk'
import {
  Badge,
  Card,
  CardContent,
  cardBrandLabel,
  Empty,
  EmptyHeader,
  EmptyMedia,
  EmptyTitle,
  Item,
  ItemActions,
  ItemContent,
  ItemDescription,
  ItemMedia,
  ItemTitle,
  PaymentIcon,
  Section,
  SectionHeader,
  SectionTitle,
  walletLabel,
} from '@spree/dashboard-ui'
import { CreditCardIcon } from '@spree/dashboard-ui/icons'
import type { ReactNode } from 'react'
import { useTranslation } from 'react-i18next'
import { useCustomerCreditCards, useCustomerPaymentSources } from '../../../hooks/use-customers'
import { PaymentMethodLogo } from '../payments/payment-method-logo'

/** A card is good through the last day of its expiry month. */
export function cardExpired(card: Pick<CreditCard, 'month' | 'year'>, now = new Date()) {
  return card.year * 12 + card.month < now.getFullYear() * 12 + now.getMonth() + 1
}

/** The cards and other ways to pay the customer saved at checkout. */
export function CustomerPaymentMethodsCard({ customer }: { customer: Customer }) {
  const { t } = useTranslation()
  const cards = useCustomerCreditCards(customer.id)
  const sources = useCustomerPaymentSources(customer.id)

  const savedCards = cards.data?.data ?? []
  const savedSources = sources.data?.data ?? []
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
        {savedCards.length + savedSources.length === 0 ? (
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
          <ul className="mx-4 divide-y">
            {savedCards.map((card) => (
              <SavedCard key={card.id} card={card} />
            ))}
            {savedSources.map((source) => (
              <SavedSource key={source.id} source={source} />
            ))}
          </ul>
        )}
      </Card>
    </Section>
  )
}

function SavedRow({
  icon,
  title,
  method,
  children,
}: {
  icon: ReactNode
  title: ReactNode
  /** The payment method it was saved with; absent once that method is deleted. */
  method?: PaymentMethod | null
  children?: ReactNode
}) {
  return (
    <li data-testid="customer-payment-method-row">
      <Item className="flex-nowrap gap-3 rounded-none border-0 px-0 py-4">
        <ItemMedia>{icon}</ItemMedia>
        <ItemContent className="min-w-0">
          <ItemTitle className="flex-wrap">{title}</ItemTitle>
          {children && (
            <ItemDescription className="flex flex-wrap items-center gap-x-3 gap-y-1">
              {children}
            </ItemDescription>
          )}
        </ItemContent>
        {method && (
          <ItemActions className="shrink-0 gap-2 text-muted-foreground text-sm">
            <PaymentMethodLogo method={method} className="size-6" />
            {method.name}
          </ItemActions>
        )}
      </Item>
    </li>
  )
}

function SavedCard({ card }: { card: CreditCard }) {
  const { t } = useTranslation()
  const brand = cardBrandLabel(card.brand) ?? t('admin.orders.detail.payments_table.card')
  const expiry = `${String(card.month).padStart(2, '0')}/${card.year}`

  return (
    <SavedRow
      method={card.payment_method}
      icon={
        <PaymentIcon name={card.brand} fallback={<CreditCardIcon />} className="h-10 rounded-lg" />
      }
      title={
        <>
          <span>{card.last4 ? `${brand} •••• ${card.last4}` : brand}</span>
          {card.default && (
            <Badge variant="secondary">{t('admin.customers.detail.payment_methods.default')}</Badge>
          )}
          {cardExpired(card) && (
            <Badge variant="destructive">
              {t('admin.customers.detail.payment_methods.expired')}
            </Badge>
          )}
        </>
      }
    >
      {card.name && <span>{card.name}</span>}
      {card.wallet_type && (
        <span className="flex items-center gap-1.5">
          <PaymentIcon name={card.wallet_type} className="h-4" />
          {walletLabel(card.wallet_type)}
        </span>
      )}
      <span className="tabular-nums">
        {t('admin.customers.detail.payment_methods.expires', { date: expiry })}
      </span>
    </SavedRow>
  )
}

function SavedSource({ source }: { source: PaymentSource }) {
  return (
    <SavedRow
      method={source.payment_method}
      icon={
        <PaymentIcon name={source.type} fallback={<CreditCardIcon />} className="h-10 rounded-lg" />
      }
      title={source.display_name}
    />
  )
}
