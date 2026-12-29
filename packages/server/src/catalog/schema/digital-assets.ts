import { ID_PREFIXES } from '@spree/core'
import { index, integer, snakeCase } from 'drizzle-orm/pg-core'
import { metadata, prefixedId, timestamps, typeName } from '../../db/columns'

const DIGITAL_ASSET_PROVIDERS = ['file'] as const

export const digitalAssets = snakeCase.table(
  'spree_digital_assets',
  {
    id: prefixedId(ID_PREFIXES.digital_asset).primaryKey(),
    variantId: prefixedId(ID_PREFIXES.variant),
    authorizedClicks: integer(),
    authorizedDays: integer(),
    providerType: typeName(DIGITAL_ASSET_PROVIDERS, {
      module: 'Spree::DigitalAssetProvider',
      family: 'DigitalAssetProvider',
    }),
    metadata: metadata(),
    ...timestamps,
  },
  (t) => [index().on(t.variantId)],
)

export type DigitalAsset = typeof digitalAssets.$inferSelect
export type DigitalAssetId = DigitalAsset['id']

/** A buyer's access to a file they bought. */
export const digitalLinks = snakeCase.table(
  'spree_digital_links',
  {
    id: prefixedId(ID_PREFIXES.digital_link).primaryKey(),
    digitalAssetId: prefixedId(ID_PREFIXES.digital_asset),
    lineItemId: prefixedId(ID_PREFIXES.line_item),
    accessCounter: integer(),
    ...timestamps,
  },
  (t) => [index().on(t.digitalAssetId), index().on(t.lineItemId)],
)

export type DigitalLink = typeof digitalLinks.$inferSelect
export type DigitalLinkId = DigitalLink['id']
