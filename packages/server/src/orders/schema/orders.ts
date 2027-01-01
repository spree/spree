import {
  ID_PREFIXES,
  ORDER_FULFILLMENT_STATUSES,
  ORDER_PAYMENT_STATUSES,
  ORDER_STATUSES,
} from '@spree/core'
import {
  boolean,
  index,
  integer,
  jsonb,
  snakeCase,
  text,
  timestamp,
  uniqueIndex,
  varchar,
} from 'drizzle-orm/pg-core'
import {
  ACTOR_TYPES,
  type Actor,
  metadata,
  money,
  polymorphicId,
  prefixedId,
  timestamps,
  typeName,
} from '../../db/columns'

/** Stored as Ruby wrote it, so its keys are snake_case. */
export interface AppliedTaxExemption {
  reason_code: string
  reason_name: string | null
  certificate_number: string | null
  /** Null for every country. */
  country_code: string | null
  /** Null for the whole country. */
  state_code: string | null
  /** Lines that differ from the rest of the order. */
  item_overrides: { item_id: string; exempt: boolean; reason_code: string | null }[]
}

/** Orders placed before Spree 6 may still carry one of the last four. */
export const orderPaymentStatuses = [
  ...ORDER_PAYMENT_STATUSES,
  'balance_due',
  'credit_owed',
  'failed',
  'void',
] as const

export const orders = snakeCase.table(
  'spree_orders',
  {
    id: prefixedId(ID_PREFIXES.order).primaryKey(),
    number: varchar({ length: 32 }),
    status: varchar({ enum: ORDER_STATUSES }).notNull().default('draft'),
    paymentStatus: varchar({ enum: orderPaymentStatuses }),
    fulfillmentStatus: varchar({ enum: ORDER_FULFILLMENT_STATUSES }),
    storeId: prefixedId(ID_PREFIXES.store),
    marketId: prefixedId(ID_PREFIXES.market),
    channelId: prefixedId(ID_PREFIXES.channel),
    /** The cart the order was placed from; null for one created by staff. */
    cartId: prefixedId(ID_PREFIXES.cart),
    customerId: prefixedId(ID_PREFIXES.customer),
    companyId: prefixedId(ID_PREFIXES.company),
    sellerId: prefixedId(ID_PREFIXES.seller),
    /** Shared by the orders one checkout was split into. */
    orderGroupId: prefixedId(ID_PREFIXES.order_group),
    email: varchar(),
    currency: varchar(),
    locale: varchar(),
    billAddressId: prefixedId(ID_PREFIXES.address),
    shipAddressId: prefixedId(ID_PREFIXES.address),
    preferredStockLocationId: prefixedId(ID_PREFIXES.stock_location),
    customerNote: text(),
    internalNote: text(),
    poNumber: varchar(),
    acceptMarketing: boolean().default(false),
    couponCode: varchar(),
    giftCardId: prefixedId(ID_PREFIXES.gift_card),
    totalQuantity: integer().default(0),
    itemTotal: money().notNull().default('0'),
    deliveryTotal: money().notNull().default('0'),
    feeTotal: money().default('0'),
    discountTotal: money().default('0'),
    adjustmentTotal: money().notNull().default('0'),
    includedTaxTotal: money().notNull().default('0'),
    additionalTaxTotal: money().default('0'),
    /** The tax exemptions the order was placed with. */
    appliedTaxExemptions: jsonb().$type<AppliedTaxExemption[]>(),
    total: money().notNull().default('0'),
    paymentTotal: money().default('0'),
    /** What the marketplace keeps of a seller's order. */
    commissionAmountTotal: money().notNull().default('0'),
    commissionTaxTotal: money().notNull().default('0'),
    commissionTotal: money().notNull().default('0'),
    completedAt: timestamp(),
    createdByType: typeName<Actor>(),
    createdById: polymorphicId(ACTOR_TYPES),
    consideredRisky: boolean().default(false),
    approvedAt: timestamp(),
    approverType: typeName<Actor>(),
    approverId: polymorphicId(ACTOR_TYPES),
    canceledAt: timestamp(),
    cancelerType: typeName<Actor>(),
    cancelerId: polymorphicId(ACTOR_TYPES),
    cancelReasonId: prefixedId(ID_PREFIXES.order_cancellation_reason),
    cancelNote: text(),
    confirmationDelivered: boolean().default(false),
    storeOwnerNotificationDelivered: boolean().default(false),
    agentUserAgent: varchar(),
    agentProfileUrl: varchar(),
    agentVerified: boolean().notNull().default(false),
    agentHandedOffAt: timestamp(),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    index().on(t.agentUserAgent),
    index().on(t.approverId),
    index().on(t.approverType, t.approverId),
    index().on(t.billAddressId),
    index().on(t.cancelReasonId),
    index().on(t.cancelerId),
    index().on(t.cancelerType, t.cancelerId),
    uniqueIndex().on(t.cartId),
    index().on(t.channelId),
    index().on(t.companyId),
    index().on(t.completedAt),
    index().on(t.confirmationDelivered),
    index().on(t.consideredRisky),
    index().on(t.couponCode),
    index().on(t.createdById),
    index().on(t.createdByType, t.createdById),
    index().on(t.customerId, t.createdById),
    index().on(t.fulfillmentStatus),
    index().on(t.giftCardId),
    index().on(t.marketId),
    uniqueIndex().on(t.number),
    index().on(t.orderGroupId),
    index().on(t.paymentStatus),
    index().on(t.poNumber),
    index().on(t.preferredStockLocationId),
    index().on(t.sellerId),
    index().on(t.shipAddressId),
    index().on(t.status),
    index().on(t.storeId),
    index().on(t.storeId, t.email),
  ],
)

export type Order = typeof orders.$inferSelect
export type OrderId = Order['id']
export type OrderStatus = Order['status']
export type OrderPaymentStatus = NonNullable<Order['paymentStatus']>
export type OrderFulfillmentStatus = NonNullable<Order['fulfillmentStatus']>

export const orderFilters = {
  /** Placed, including one canceled later. */
  complete: { completedAt: { isNotNull: true } },
  incomplete: { completedAt: { isNull: true } },
} as const
