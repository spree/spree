import { DELIVERY_ZONE_MEMBER_TYPES, ID_PREFIXES } from '@spree/core'
import { index, snakeCase, uniqueIndex, varchar } from 'drizzle-orm/pg-core'
import { metadata, prefixedId, timestamps } from '../../db/columns'

export const deliveryZones = snakeCase.table(
  'spree_delivery_zones',
  {
    id: prefixedId(ID_PREFIXES.delivery_zone).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store).notNull(),
    name: varchar().notNull(),
    deliveryProfileId: prefixedId(ID_PREFIXES.delivery_profile),
    deliveryOriginGroupId: prefixedId(ID_PREFIXES.delivery_origin_group),
    description: varchar(),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [
    index().on(t.deliveryOriginGroupId),
    index().on(t.deliveryProfileId),
    index().on(t.storeId),
    uniqueIndex().on(t.storeId, t.name),
  ],
)

export type DeliveryZone = typeof deliveryZones.$inferSelect
export type DeliveryZoneId = DeliveryZone['id']

export const deliveryZoneMembers = snakeCase.table(
  'spree_delivery_zone_members',
  {
    id: prefixedId(ID_PREFIXES.delivery_zone_member).primaryKey(),
    deliveryZoneId: prefixedId(ID_PREFIXES.delivery_zone).notNull(),
    memberType: varchar({ enum: DELIVERY_ZONE_MEMBER_TYPES }).notNull(),
    postalCodePrefix: varchar(),
    postalCodeFrom: varchar(),
    postalCodeTo: varchar(),
    countryCode: varchar(),
    stateCode: varchar(),
    ...timestamps,
  },
  (t) => [index().on(t.countryCode), index().on(t.deliveryZoneId)],
)

export type DeliveryZoneMember = typeof deliveryZoneMembers.$inferSelect
export type DeliveryZoneMemberId = DeliveryZoneMember['id']
