import type { Cart } from '@spree/admin-sdk'
import {
  adminClient,
  DetailList,
  formatStoreDateTime,
  PageHeader,
  PurchaseTotalsRows,
  ReadRow,
  unfulfilledItemRows,
  useStore,
} from '@spree/dashboard-core'
import {
  Badge,
  Card,
  CardContent,
  CardSection,
  Empty,
  EmptyHeader,
  EmptyMedia,
  EmptyTitle,
  FulfillmentItemList,
  RelativeTime,
  Section,
  SectionHeader,
  SectionTitle,
  StatusBadge,
} from '@spree/dashboard-ui'
import { ReceiptTextIcon, ShoppingCartIcon } from '@spree/dashboard-ui/icons'
import { useTranslation } from 'react-i18next'
import { LineItemPriceSource } from '../orders/line-item-price-source'
import { PurchaseContextRows } from '../orders/order-summary-card'
import { useProductLink } from '../variant-link'

/**
 * A cart's id as the dashboard shows it: without its `cart_` prefix, in
 * capitals so it reads like an order number. Display only: the id itself is
 * case-sensitive, so this form cannot be looked up.
 */
export function cartReference(id: string): string {
  return id.replace(/^cart_/, '').toUpperCase()
}

/**
 * The cart's header, as a draft order's reads: who it is for, its status, and
 * when it was started and last changed. Read-only, so it has no actions.
 */
export function CartHeader({ cart }: { cart: Cart }) {
  const { t } = useTranslation()
  const { timezone } = useStore()

  return (
    <PageHeader
      title={cart.contact_email ?? cart.contact_name ?? t('admin.carts.detail.guest_title')}
      subtitle={
        <span className="flex flex-wrap gap-x-3">
          <span className="tabular-nums">{cartReference(cart.id)}</span>
          <RelativeTime
            iso={cart.created_at}
            prefix={t('admin.carts.detail.started_prefix')}
            timezone={timezone}
          />
          <RelativeTime
            iso={cart.updated_at}
            prefix={t('admin.carts.detail.last_activity_prefix')}
            timezone={timezone}
          />
        </span>
      }
      backTo="orders/carts"
      badges={
        cart.status && (
          <StatusBadge status={cart.status} label={t(`admin.carts.statuses.${cart.status}`)} />
        )
      }
      resource={{ id: cart.id }}
      jsonPreview={{
        title: `Cart ${cart.id}`,
        fetch: () => adminClient.carts.get(cart.id, { expand: ['customer', 'channel'] }),
        endpoint: `/api/v3/admin/carts/${cart.id}`,
      }}
    />
  )
}

/**
 * What the shopper put in the cart, drawn with the item rows a draft order's
 * unfulfilled units use. A cart has no fulfillments yet, so every unit is in
 * one group.
 */
export function CartItemsSection({ cart }: { cart: Cart }) {
  const { t } = useTranslation()
  const productLink = useProductLink()
  const byId = new Map(cart.items.map((item) => [item.id, item]))
  const rows = unfulfilledItemRows(cart.items, []).map((row) => {
    const lineItem = byId.get(row.key)
    return {
      ...row,
      optionsText: [row.optionsText, lineItem?.sku].filter(Boolean).join(' · ') || null,
      priceSource: lineItem ? <LineItemPriceSource lineItem={lineItem} /> : undefined,
    }
  })

  return (
    <Section>
      <SectionHeader>
        <SectionTitle>
          <ShoppingCartIcon className="size-4" />
          {t('admin.carts.detail.items')}
          <Badge variant="outline">{cart.total_quantity}</Badge>
        </SectionTitle>
      </SectionHeader>
      <Card>
        <CardContent>
          {rows.length === 0 ? (
            <Empty className="py-4">
              <EmptyHeader>
                <EmptyMedia variant="icon">
                  <ShoppingCartIcon />
                </EmptyMedia>
                <EmptyTitle>{t('admin.carts.detail.empty')}</EmptyTitle>
              </EmptyHeader>
            </Empty>
          ) : (
            <FulfillmentItemList rows={rows} productLink={productLink} />
          )}
        </CardContent>
      </Card>
    </Section>
  )
}

/**
 * What the cart comes to, with the order summary's own rows: the totals, the
 * cart's dates, and where it was started.
 */
export function CartSummaryCard({ cart }: { cart: Cart }) {
  const { t } = useTranslation()
  const { timezone } = useStore()

  return (
    <Section>
      <SectionHeader>
        <SectionTitle tint="green">
          <ReceiptTextIcon className="size-4" />
          {t('admin.pages.orders.detail.section_summary')}
        </SectionTitle>
      </SectionHeader>
      <Card>
        <CardContent className="flex flex-col">
          <PurchaseTotalsRows purchase={cart} />
        </CardContent>
        <CardContent className="mx-5 border-t border-border-subtle px-0">
          <DetailList>
            <ReadRow label={t('admin.carts.started')}>
              {formatStoreDateTime(cart.created_at, timezone)}
            </ReadRow>
            <ReadRow label={t('admin.carts.last_activity')}>
              {formatStoreDateTime(cart.updated_at, timezone)}
            </ReadRow>

            <PurchaseContextRows
              channel={cart.channel}
              market={cart.market}
              locale={cart.locale}
              currency={cart.currency}
            />
          </DetailList>
        </CardContent>
      </Card>
    </Section>
  )
}

/**
 * Whether the shopper ticked marketing emails at checkout, under the cart's
 * customer and addresses. Not the customer account's own choice: a cart cannot
 * tell a refusal from a shopper who was never asked.
 */
export function CartMarketingSection({ cart }: { cart: Cart }) {
  const { t } = useTranslation()

  return (
    <CardSection title={t('admin.carts.detail.marketing')}>
      <span className="text-muted-foreground">
        {cart.accept_marketing
          ? t('admin.carts.detail.marketing_yes')
          : t('admin.carts.detail.marketing_no')}
      </span>
    </CardSection>
  )
}
