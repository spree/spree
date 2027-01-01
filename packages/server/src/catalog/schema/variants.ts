import { ID_PREFIXES, PURCHASE_UNITS } from '@spree/core'
import {
  boolean,
  index,
  integer,
  numeric,
  snakeCase,
  timestamp,
  varchar,
} from 'drizzle-orm/pg-core'
import { metadata, money, prefixedId, softDelete, timestamps } from '../../db/columns'

const measure = () => numeric({ precision: 8, scale: 2 })

export const variants = snakeCase.table(
  'spree_variants',
  {
    id: prefixedId(ID_PREFIXES.variant).primaryKey(),
    productId: prefixedId(ID_PREFIXES.product),
    sellerId: prefixedId(ID_PREFIXES.seller),
    sku: varchar().notNull().default(''),
    barcode: varchar(),
    position: integer(),
    primaryMediaId: prefixedId(ID_PREFIXES.media),
    costPrice: money(),
    costCurrency: varchar(),
    taxCategoryId: prefixedId(ID_PREFIXES.tax_category),
    trackInventory: boolean().default(true),
    discontinueOn: timestamp(),
    preorderable: boolean().default(false),
    preorderShipsAt: timestamp(),
    /** How many units may be sold beyond the stock; null for no limit. */
    backorderLimit: integer(),
    deliveryProfileId: prefixedId(ID_PREFIXES.delivery_profile),
    weight: measure().default('0'),
    weightUnit: varchar({ enum: ['g', 'kg', 'lb', 'oz'] }),
    height: measure(),
    width: measure(),
    depth: measure(),
    dimensionsUnit: varchar({ enum: ['mm', 'cm', 'in', 'ft'] }),
    hsCode: varchar(),
    countryOfOrigin: varchar(),
    customsDescription: varchar(),
    purchaseUnit: varchar({ enum: PURCHASE_UNITS }),
    minimumOrderQuantity: integer(),
    orderMultiple: integer(),
    unitsPerCarton: integer(),
    cartonWeight: measure(),
    cartonPackageTypeId: prefixedId(ID_PREFIXES.package_type),
    cartonsPerPallet: integer(),
    metadata: metadata(),
    ...timestamps,
    ...softDelete,
  },
  (t) => [
    index().on(t.barcode),
    index().on(t.cartonPackageTypeId),
    index().on(t.deletedAt),
    index().on(t.deliveryProfileId),
    index().on(t.discontinueOn),
    index().on(t.position),
    index().on(t.primaryMediaId),
    index().on(t.productId),
    index().on(t.sellerId),
    index().on(t.sku),
    index().on(t.taxCategoryId),
    index().on(t.trackInventory),
  ],
)

export type Variant = typeof variants.$inferSelect
export type VariantId = Variant['id']
