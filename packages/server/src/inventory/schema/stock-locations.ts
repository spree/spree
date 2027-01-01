import { ID_PREFIXES, PICKUP_STOCK_POLICIES, type StockLocationKind } from '@spree/core'
import { boolean, index, integer, snakeCase, text, varchar } from 'drizzle-orm/pg-core'
import { prefixedId, softDelete, timestamps } from '../../db/columns'

export const stockLocations = snakeCase.table(
  'spree_stock_locations',
  {
    id: prefixedId(ID_PREFIXES.stock_location).primaryKey(),
    storeId: prefixedId(ID_PREFIXES.store),
    name: varchar(),
    kind: varchar().$type<StockLocationKind>().notNull().default('warehouse'),
    sellerId: prefixedId(ID_PREFIXES.seller),
    default: boolean().notNull().default(false),
    address1: varchar(),
    address2: varchar(),
    city: varchar(),
    stateName: varchar(),
    zipcode: varchar(),
    phone: varchar(),
    active: boolean().default(true),
    backorderableDefault: boolean().default(false),
    propagateAllVariants: boolean().default(false),
    adminName: varchar(),
    company: varchar(),
    pickupEnabled: boolean().notNull().default(false),
    pickupStockPolicy: varchar({ enum: PICKUP_STOCK_POLICIES }).notNull().default('local'),
    pickupReadyInMinutes: integer(),
    pickupInstructions: text(),
    countryCode: varchar(),
    stateCode: varchar(),
    returnsEnabled: boolean().notNull().default(true),
    ...timestamps,
    ...softDelete,
  },
  (t) => [
    index().on(t.active),
    index().on(t.backorderableDefault),
    index().on(t.deletedAt),
    index().on(t.kind),
    index().on(t.pickupEnabled),
    index().on(t.propagateAllVariants),
    index().on(t.returnsEnabled),
    index().on(t.sellerId),
    index().on(t.storeId),
  ],
)

export type StockLocation = typeof stockLocations.$inferSelect
export type StockLocationId = StockLocation['id']
