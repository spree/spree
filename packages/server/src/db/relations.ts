/**
 * The associations Rails declares between the covered tables, by area. A relation
 * to a table with `deletedAt` leaves out deleted rows wherever Rails does.
 *
 * An association through a table with records of its own, such as `products` of an
 * order, has no relation: read it through the one in between (`lineItems`, then
 * `variant`).
 *
 * Custom fields, external references and files can belong to many kinds of record, so
 * they are read from the record's side: `product.customFields`.
 */
import { catalogRelations } from '../catalog/relations'
import { customersRelations } from '../customers/relations'
import { fulfillmentRelations } from '../fulfillment/relations'
import { importsExportsRelations } from '../imports-exports/relations'
import { integrationsRelations } from '../integrations/relations'
import { inventoryRelations } from '../inventory/relations'
import { ordersRelations } from '../orders/relations'
import { paymentsRelations } from '../payments/relations'
import { promotionsRelations } from '../promotions/relations'
import { sellersRelations } from '../sellers/relations'
import { settingsRelations } from '../settings/relations'
import { sharedRelations } from '../shared/relations'
import { staffRelations } from '../staff/relations'
import * as schema from './schema'

type Relations = ReturnType<typeof catalogRelations> &
  ReturnType<typeof customersRelations> &
  ReturnType<typeof fulfillmentRelations> &
  ReturnType<typeof importsExportsRelations> &
  ReturnType<typeof integrationsRelations> &
  ReturnType<typeof inventoryRelations> &
  ReturnType<typeof ordersRelations> &
  ReturnType<typeof paymentsRelations> &
  ReturnType<typeof promotionsRelations> &
  ReturnType<typeof sellersRelations> &
  ReturnType<typeof settingsRelations> &
  ReturnType<typeof sharedRelations> &
  ReturnType<typeof staffRelations>

// The type is written out because TypeScript refuses to spell out one this long.
export const relationsBetween = (tables: typeof schema): Relations => ({
  ...catalogRelations(tables),
  ...customersRelations(tables),
  ...fulfillmentRelations(tables),
  ...importsExportsRelations(tables),
  ...integrationsRelations(tables),
  ...inventoryRelations(tables),
  ...ordersRelations(tables),
  ...paymentsRelations(tables),
  ...promotionsRelations(tables),
  ...sellersRelations(tables),
  ...settingsRelations(tables),
  ...sharedRelations(tables),
  ...staffRelations(tables),
})

export const relations = relationsBetween(schema)
