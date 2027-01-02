/**
 * The associations Rails declares between the covered tables, by area. A relation
 * to a table with `deletedAt` leaves out deleted rows wherever Rails does.
 *
 * An association through another association, such as `products` of an order, has
 * no relation: read it through the one in between (`lineItems`, then `variant`).
 * Neither has one whose target is not covered, such as `created_by` of an order.
 *
 * Custom fields, external references and files can belong to many kinds of record, so
 * they are read from the record's side: `product.customFields`.
 */
import { catalogRelations } from '../catalog/relations'
import { customersRelations } from '../customers/relations'
import { ordersRelations } from '../orders/relations'
import { sharedRelations } from '../shared/relations'
import * as schema from './schema'

export const relationsBetween = (tables: typeof schema) => ({
  ...catalogRelations(tables),
  ...customersRelations(tables),
  ...ordersRelations(tables),
  ...sharedRelations(tables),
})

export const relations = relationsBetween(schema)
