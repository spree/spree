import { ID_PREFIXES } from '@spree/core'
import { boolean, index, integer, snakeCase, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import { prefixedId, timestamps, typeName } from '../../db/columns'

const DELIVERY_PROFILE_TYPES = ['digital', 'shipping'] as const

export const deliveryProfiles = snakeCase.table(
  'spree_delivery_profiles',
  {
    id: prefixedId(ID_PREFIXES.delivery_profile).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store),
    name: varchar(),
    type: typeName(DELIVERY_PROFILE_TYPES, { module: 'Spree::DeliveryProfiles' }),
    default: boolean().notNull().default(false),
    position: integer().default(0),
    ...timestamps,
  },
  (t) => [index().on(t.name), index().on(t.storeId), index().on(t.type)],
)

export type DeliveryProfile = typeof deliveryProfiles.$inferSelect
export type DeliveryProfileId = DeliveryProfile['id']

/**
 * Stock locations of a delivery profile that share its zones and methods. A group
 * without locations stands for all of them.
 */
export const deliveryOriginGroups = snakeCase.table(
  'spree_delivery_origin_groups',
  {
    id: prefixedId(ID_PREFIXES.delivery_origin_group).primaryKey(),
    name: varchar(),
    deliveryProfileId: prefixedId(ID_PREFIXES.delivery_profile).notNull(),
    position: integer().default(0),
    ...timestamps,
  },
  (t) => [index().on(t.deliveryProfileId)],
)

export type DeliveryOriginGroup = typeof deliveryOriginGroups.$inferSelect
export type DeliveryOriginGroupId = DeliveryOriginGroup['id']

export const deliveryOriginGroupLocations = snakeCase.table(
  'spree_delivery_origin_group_locations',
  {
    deliveryOriginGroupId: prefixedId(ID_PREFIXES.delivery_origin_group).notNull(),
    stockLocationId: prefixedId(ID_PREFIXES.stock_location).notNull(),
    ...timestamps,
  },
  (t) => [
    index().on(t.deliveryOriginGroupId),
    uniqueIndex().on(t.deliveryOriginGroupId, t.stockLocationId),
    index().on(t.stockLocationId),
  ],
)

export type DeliveryOriginGroupLocation = typeof deliveryOriginGroupLocations.$inferSelect
