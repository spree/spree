import type { CreditCard, Customer, PaymentMethod, PaymentSource } from '@spree/admin-sdk'
import { Subject, usePermissions } from '@spree/dashboard-core'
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
  RowActions,
  Section,
  SectionHeader,
  SectionTitle,
  useConfirm,
  walletLabel,
} from '@spree/dashboard-ui'
import { CreditCardIcon } from '@spree/dashboard-ui/icons'
import type { ReactNode } from 'react'
import { useTranslation } from 'react-i18next'
import {
  useCustomerCreditCards,
  useCustomerPaymentSources,
  useDeleteCustomerCreditCard,
  useDeleteCustomerPaymentSource,
} from '../../../hooks/use-customers'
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
  const { permissions } = usePermissions()
  const confirm = useConfirm()
  const deleteCard = useDeleteCustomerCreditCard(customer.id)
  const deleteSource = useDeleteCustomerPaymentSource(customer.id)
  const canRemove = permissions.can('update', Subject.Customer)

  // Removing one is immediate, so it names what goes.
  async function remove(name: string, run: () => void) {
    if (
      await confirm({
        message: t('admin.customers.detail.payment_methods.remove_confirm', { name }),
        variant: 'destructive',
        confirmLabel: t('admin.actions.remove'),
      })
    ) {
      run()
    }
  }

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
              <SavedCard
                key={card.id}
                card={card}
                onRemove={
                  canRemove ? (name) => remove(name, () => deleteCard.mutate(card.id)) : undefined
                }
              />
            ))}
            {savedSources.map((source) => (
              <SavedSource
                key={source.id}
                source={source}
                onRemove={
                  canRemove
                    ? (name) => remove(name, () => deleteSource.mutate(source.id))
                    : undefined
                }
              />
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
  onRemove,
  children,
}: {
  icon: ReactNode
  title: ReactNode
  onRemove?: () => void
  /** The payment method it was saved with; absent once that method is deleted. */
  method?: PaymentMethod | null
  children?: ReactNode
}) {
  const { t } = useTranslation()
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
        {(method || onRemove) && (
          <ItemActions className="shrink-0 gap-3">
            {method && (
              <span className="flex items-center gap-2 text-muted-foreground text-sm">
                <PaymentMethodLogo method={method} className="size-6" />
                {method.name}
              </span>
            )}
            {onRemove && (
              <RowActions
                actions={[
                  {
                    key: 'delete',
                    label: t('admin.actions.remove'),
                    destructive: true,
                    onSelect: onRemove,
                  },
                ]}
              />
            )}
          </ItemActions>
        )}
      </Item>
    </li>
  )
}

function SavedCard({ card, onRemove }: { card: CreditCard; onRemove?: (name: string) => void }) {
  const { t } = useTranslation()
  const brand = cardBrandLabel(card.brand) ?? t('admin.orders.detail.payments_table.card')
  const label = card.last4 ? `${brand} •••• ${card.last4}` : brand
  const expiry = `${String(card.month).padStart(2, '0')}/${card.year}`

  return (
    <SavedRow
      method={card.payment_method}
      onRemove={onRemove && (() => onRemove(label))}
      icon={
        <PaymentIcon name={card.brand} fallback={<CreditCardIcon />} className="h-10 rounded-lg" />
      }
      title={
        <>
          <span>{label}</span>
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

function SavedSource({
  source,
  onRemove,
}: {
  source: PaymentSource
  onRemove?: (name: string) => void
}) {
  return (
    <SavedRow
      method={source.payment_method}
      onRemove={onRemove && (() => onRemove(source.display_name))}
      icon={
        <PaymentIcon name={source.type} fallback={<CreditCardIcon />} className="h-10 rounded-lg" />
      }
      title={source.display_name}
    />
  )
}
