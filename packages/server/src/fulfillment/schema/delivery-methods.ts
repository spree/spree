import { ID_PREFIXES } from '@spree/core'
import {
  boolean,
  index,
  integer,
  numeric,
  snakeCase,
  uniqueIndex,
  varchar,
} from 'drizzle-orm/pg-core'
import {
  metadata,
  money,
  preferences,
  prefixedId,
  softDelete,
  timestamps,
  typeName,
} from '../../db/columns'

const FULFILLMENT_PROVIDER_CLASSES = {
  digital: 'Spree::FulfillmentProvider::Digital',
  manual: 'Spree::FulfillmentProvider::Manual',
  pickup: 'Spree::FulfillmentProvider::Pickup',
  pickup_point: 'Spree::FulfillmentProvider::PickupPoint',
  // From Spree's own gems.
  easy_post: 'SpreeEasyPost::FulfillmentProvider',
}
const RATE_PROVIDER_CLASSES = {
  freight: 'Spree::DeliveryRateProvider::Freight',
  internal: 'Spree::DeliveryRateProvider::Internal',
  // From Spree's own gems.
  easy_post: 'SpreeEasyPost::DeliveryRateProvider',
}

export const deliveryMethods = snakeCase.table(
  'spree_delivery_methods',
  {
    id: prefixedId(ID_PREFIXES.delivery_method).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store),
    name: varchar(),
    code: varchar(),
    taxCategoryId: prefixedId(ID_PREFIXES.tax_category),
    deliveryProfileId: prefixedId(ID_PREFIXES.delivery_profile),
    deliveryOriginGroupId: prefixedId(ID_PREFIXES.delivery_origin_group),
    deliveryZoneId: prefixedId(ID_PREFIXES.delivery_zone),
    sellerId: prefixedId(ID_PREFIXES.seller),
    trackingUrl: varchar(),
    /** The name staff see. */
    adminName: varchar(),
    estimatedTransitBusinessDaysMin: integer(),
    estimatedTransitBusinessDaysMax: integer(),
    storefrontVisible: boolean().notNull(),
    fulfillmentProvider: typeName(FULFILLMENT_PROVIDER_CLASSES),
    pickupPointProvider: typeName(),
    rateProvider: typeName(RATE_PROVIDER_CLASSES),
    markupFlat: money(),
    markupPercent: numeric({ precision: 8, scale: 2 }),
    availableToSellers: boolean().notNull(),
    metadata: metadata(),
    ...timestamps,
    ...softDelete,
  },
  (t) => [
    index().on(t.deletedAt),
    index().on(t.deliveryOriginGroupId),
    index().on(t.deliveryProfileId),
    index().on(t.deliveryZoneId),
    index().on(t.sellerId),
    index().on(t.storeId),
    index().on(t.taxCategoryId),
  ],
)

export type DeliveryMethod = typeof deliveryMethods.$inferSelect
export type DeliveryMethodId = DeliveryMethod['id']

const DELIVERY_METHOD_RULE_CLASSES = {
  channel_rule: 'Spree::DeliveryMethodRules::ChannelRule',
  company_rule: 'Spree::DeliveryMethodRules::CompanyRule',
  excluded_products_rule: 'Spree::DeliveryMethodRules::ExcludedProductsRule',
  item_total_rule: 'Spree::DeliveryMethodRules::ItemTotalRule',
  volume_rule: 'Spree::DeliveryMethodRules::VolumeRule',
  weight_rule: 'Spree::DeliveryMethodRules::WeightRule',
}

export const deliveryMethodRules = snakeCase.table(
  'spree_delivery_method_rules',
  {
    id: prefixedId(ID_PREFIXES.delivery_method_rule).primaryKey(),
    type: typeName(DELIVERY_METHOD_RULE_CLASSES).notNull(),
    deliveryMethodId: prefixedId(ID_PREFIXES.delivery_method).notNull(),
    active: boolean(),
    preferences: preferences(),
    ...timestamps,
  },
  (t) => [index().on(t.deliveryMethodId), uniqueIndex().on(t.deliveryMethodId, t.type)],
)

export type DeliveryMethodRule = typeof deliveryMethodRules.$inferSelect
export type DeliveryMethodRuleId = DeliveryMethodRule['id']

export const deliveryMethodRuleProducts = snakeCase.table(
  'spree_delivery_method_rule_products',
  {
    deliveryMethodRuleId: prefixedId(ID_PREFIXES.delivery_method_rule).notNull(),
    productId: prefixedId(ID_PREFIXES.product).notNull(),
    ...timestamps,
  },
  (t) => [uniqueIndex().on(t.deliveryMethodRuleId, t.productId), index().on(t.productId)],
)

export type DeliveryMethodRuleProduct = typeof deliveryMethodRuleProducts.$inferSelect

/** A carrier's service that a delivery method offers. */
export const deliveryMethodServices = snakeCase.table(
  'spree_delivery_method_services',
  {
    id: prefixedId(ID_PREFIXES.delivery_method_service).primaryKey(),
    label: varchar(),
    deliveryMethodId: prefixedId(ID_PREFIXES.delivery_method).notNull(),
    carrier: varchar().notNull(),
    service: varchar().notNull(),
    markupFlat: money(),
    markupPercent: numeric({ precision: 8, scale: 2 }),
    position: integer(),
    ...timestamps,
  },
  (t) => [
    index().on(t.deliveryMethodId),
    uniqueIndex().on(t.deliveryMethodId, t.carrier, t.service),
  ],
)

export type DeliveryMethodService = typeof deliveryMethodServices.$inferSelect
export type DeliveryMethodServiceId = DeliveryMethodService['id']

export const deliveryMethodStockLocations = snakeCase.table(
  'spree_delivery_method_stock_locations',
  {
    deliveryMethodId: prefixedId(ID_PREFIXES.delivery_method).notNull(),
    stockLocationId: prefixedId(ID_PREFIXES.stock_location).notNull(),
    ...timestamps,
  },
  (t) => [uniqueIndex().on(t.deliveryMethodId, t.stockLocationId), index().on(t.stockLocationId)],
)

export type DeliveryMethodStockLocation = typeof deliveryMethodStockLocations.$inferSelect
